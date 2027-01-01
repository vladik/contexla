# Run from platform with MIX_ENV=test and a disposable MIX_TEST_PARTITION
# beginning with _agent_mcp_proof. See docs/development/mcp.md.
import Ecto.Query

alias Contexla.Platform.{Applications, Identity, Repo}
alias Contexla.Platform.Identity.UserContext
alias Contexla.Platform.Intelligence.{ApprovalRequest, Approvals, Session, Sessions}
alias Contexla.Platform.Operations.Run
alias Contexla.Applications.ContentIntegrityMonitor.{Monitor, Package}

partition = System.fetch_env!("MIX_TEST_PARTITION")

unless Mix.env() == :test and String.starts_with?(partition, "_agent_mcp_proof") and
         Repo.config()[:database] == "contexla_test#{partition}" do
  raise "Run this proof only in a disposable Agent/MCP test partition"
end

Logger.configure(level: :warning)
endpoint = Contexla.Platform.Web.Endpoint
base_url = "http://127.0.0.1:4117"
config = Application.fetch_env!(:contexla, endpoint)

Application.put_env(
  :contexla,
  Repo,
  Keyword.merge(Repo.config(), pool: DBConnection.ConnectionPool, pool_size: 16)
)

Application.put_env(
  :contexla,
  endpoint,
  Keyword.merge(config,
    server: true,
    url: [host: "127.0.0.1", port: 4117],
    http: [ip: {127, 0, 0, 1}, port: 4117],
    watchers: []
  )
)

{:ok, _} = Application.ensure_all_started(:contexla)
Application.put_env(:contexla, :intelligence_providers, [])

suffix = Ecto.UUID.generate()
password = Base.url_encode64(:crypto.strong_rand_bytes(24), padding: false)

create_user = fn role ->
  {:ok, user} =
    Identity.create_user(%{
      email: "#{role}-#{suffix}@example.invalid",
      name: "Local acceptance #{role}",
      password: password
    })

  user |> Ecto.Changeset.change(role: role, must_change_password: false) |> Repo.update!()
end

admin = create_user.(:admin)
operator = create_user.(:operator)
admin_ctx = UserContext.for_user(admin)
{:ok, token, token_record} = Identity.create_api_token(operator, "Local MCP acceptance")

create_instance = fn label ->
  {:ok, instance} =
    Applications.create_instance(admin_ctx, %{
      "application_id" => Package.definition().id,
      "name" => "#{label} #{suffix}",
      "config" => %{"purpose" => "Disposable MCP approval verification"}
    })

  instance
end

approve_instance = create_instance.("Approval proof")
reject_instance = create_instance.("Rejection proof")
session_count = Repo.aggregate(Session, :count)

mcp = fn args ->
  case System.cmd(
         "python",
         ["../scripts/mcp_acceptance.py", "--url", base_url <> "/api/mcp" | args],
         env: [{"CONTEXLA_ACCEPTANCE_TOKEN", token}],
         stderr_to_stdout: true
       ) do
    {output, 0} -> Jason.decode!(output)
    {_output, status} -> raise "MCP acceptance client exited with status #{status}"
  end
end

try do
  %{"approve" => approve_id, "reject" => reject_id} =
    mcp.(["request", approve_instance.id, reject_instance.id])

  false =
    Repo.exists?(
      from r in Run,
        where: r.application_instance_id in ^[approve_instance.id, reject_instance.id]
    )

  ^session_count = Repo.aggregate(Session, :count)

  case System.cmd("node", ["../scripts/agent-browser-acceptance.cjs", approve_id, reject_id],
         env: [
           {"CONTEXLA_PROOF_URL", base_url},
           {"CONTEXLA_PROOF_EMAIL", admin.email},
           {"CONTEXLA_PROOF_PASSWORD", password}
         ],
         stderr_to_stdout: true
       ) do
    {output, 0} -> IO.write(output)
    {output, status} -> raise "Browser proof failed (#{status}): #{output}"
  end

  %{"run_id" => run_id, "status" => "succeeded", "rejected" => true} =
    mcp.(["verify", approve_id, reject_id])

  [%Run{id: ^run_id, status: :succeeded} = run] =
    Repo.all(
      from r in Run,
        where: r.application_instance_id in ^[approve_instance.id, reject_instance.id]
    )

  true = run.invoked_by_user_id == operator.id and run.approved_by_user_id == admin.id

  %ApprovalRequest{agent_session_id: nil, application_version: version} =
    Repo.get!(ApprovalRequest, approve_id)

  true = version == run.application_version

  %ApprovalRequest{agent_session_id: nil, status: "rejected", run_id: nil} =
    Repo.get!(ApprovalRequest, reject_id)

  ^session_count = Repo.aggregate(Session, :count)
  true = Repo.exists?(from m in Monitor, where: m.application_instance_id == ^approve_instance.id)
  false = Repo.exists?(from m in Monitor, where: m.application_instance_id == ^reject_instance.id)

  IO.puts(
    "MCP 2025-11-25 verified one successful Invocation, zero rejected Invocations, and zero Agent Sessions."
  )

  if System.get_env("CONTEXLA_PROOF_PHASE6") == "1" do
    race_approve = create_instance.("Competing approvals")
    race_decision = create_instance.("Competing decisions")

    %{"approve" => first_race, "reject" => second_race} =
      mcp.(["request", race_approve.id, race_decision.id])

    race = fn id, actions ->
      for decide <- actions do
        Task.async(fn -> decide.(admin_ctx, id) end)
      end
      |> Task.await_many()
    end

    results = race.(first_race, [&Approvals.approve/2, &Approvals.approve/2])
    1 = Enum.count(results, &match?({:ok, %{status: "approved"}}, &1))
    1 = Enum.count(results, &match?({:error, {:already_resolved, "approved"}}, &1))

    1 =
      Repo.aggregate(from(r in Run, where: r.application_instance_id == ^race_approve.id), :count)

    results = race.(second_race, [&Approvals.approve/2, &Approvals.reject/2])
    [{:ok, %{status: status}}] = Enum.filter(results, &match?({:ok, _}, &1))
    expected = if status == "approved", do: 1, else: 0

    ^expected =
      Repo.aggregate(
        from(r in Run, where: r.application_instance_id == ^race_decision.id),
        :count
      )

    IO.puts(
      "Competing approval and rejection decisions were verified with the real PostgreSQL connection pool."
    )

    sessions =
      for label <- ["First", "Second"] do
        {:ok, session} =
          Sessions.create_session(admin_ctx, %{
            provider_key: "unavailable-fixture",
            model: "fixture"
          })

        {:ok, _} = Sessions.set_title(session, "#{label} acceptance session")
        {:ok, _} = Sessions.append_turn(session.id, "assistant", "#{label} stored fixture")
        session
      end

    [first, second] = sessions

    case System.cmd(
           "node",
           ["../scripts/agent-browser-acceptance.cjs", "--integrated", first.id, second.id],
           env: [
             {"CONTEXLA_PROOF_URL", base_url},
             {"CONTEXLA_PROOF_EMAIL", admin.email},
             {"CONTEXLA_PROOF_OTHER_EMAIL", operator.email},
             {"CONTEXLA_PROOF_PASSWORD", password}
           ],
           stderr_to_stdout: true
         ) do
      {output, 0} -> IO.write(output)
      {output, status} -> raise "Integrated browser proof failed (#{status}): #{output}"
    end
  end
after
  Identity.revoke_api_token(token_record.id, operator.id)
end
