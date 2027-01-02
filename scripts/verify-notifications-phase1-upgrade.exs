# Run from platform in MIX_ENV=test on a disposable _notifications_phase1_upgrade partition.
# Apply migrations through 20270101140943, run with seed, migrate fully, then run with verify.
alias Contexla.Platform.{Identity, Repo, Secrets}
alias Contexla.Platform.Applications.Instance
alias Contexla.Platform.Connections.{Connection, Subscription}
alias Contexla.Platform.Identity.UserContext
alias Contexla.Platform.Notifications.{Policy, Recipient, Resource, DeliveryWorker}
alias Contexla.Platform.Scheduling.Operation

partition = System.fetch_env!("MIX_TEST_PARTITION")

unless Mix.env() == :test and String.starts_with?(partition, "_notifications_phase1_upgrade") and
         Repo.config()[:database] == "contexla_test#{partition}" do
  raise "Use a disposable Notifications upgrade partition"
end

Logger.configure(level: :warning)
{:ok, _} = Application.ensure_all_started(:ecto_sql)
{:ok, _} = Repo.start_link(pool: DBConnection.ConnectionPool)

group_id = "70b9511b-427c-4d10-a356-962066fe879d"
recipient_id = "b6de11db-b9ef-4d7e-951b-829ae9cb9be9"

case System.argv() do
  ["seed"] ->
    %{rows: [[nil]]} = Repo.query!("SELECT to_regclass('notification_resources')")
    password = Base.url_encode64(:crypto.strong_rand_bytes(24), padding: false)

    {:ok, user} =
      Identity.create_user(%{
        email: "notification-migration@example.invalid",
        name: "Migration fixture",
        password: password
      })

    user = user |> Ecto.Changeset.change(role: :admin) |> Repo.update!()
    ctx = UserContext.for_user(user)

    Repo.query!(
      "INSERT INTO notification_groups (id, name, inserted_at, updated_at) VALUES ($1::text::uuid, 'Legacy fixture', now(), now())",
      [group_id]
    )

    Repo.insert!(%Recipient{
      id: recipient_id,
      group_id: group_id,
      channel: "webhook_url",
      address: "https://secured.local/fixture"
    })

    for {slot, payload} <- [
          {"address", %{"url" => "http://127.0.0.1:4119/verification-fixture"}},
          {"signing_secret",
           %{"secret" => Base.encode16(:crypto.strong_rand_bytes(32), case: :lower)}}
        ] do
      {:ok, secret} = Secrets.create(ctx, %{name: "Migration fixture #{slot}"}, payload)
      {:ok, _} = Secrets.assign(ctx, secret.id, "notification_recipient", recipient_id, slot)
    end

    application = %Instance{
      application_id: "com.contexla.verification.fixture",
      application_version: "0.1.0",
      config: %{},
      created_by_user_id: user.id
    }

    first = Repo.insert!(%{application | name: "Active fixture", status: :active})
    second = Repo.insert!(%{application | name: "Archived fixture", status: :archived})
    connection = Repo.insert!(%Connection{name: "Connection fixture", connector_key: "fixture"})

    for {instance, operation, group} <- [
          {first, "fixture.configured", group_id},
          {first, "fixture.off", nil},
          {second, "fixture.archived", group_id}
        ] do
      Repo.insert!(%Operation{
        application_instance_id: instance.id,
        operation_id: operation,
        cron_expression: "* * * * *",
        notification_group_id: group
      })
    end

    Repo.insert!(%Subscription{
      application_instance_id: first.id,
      connection_id: connection.id,
      operation_id: "fixture.webhook",
      notification_group_id: group_id,
      enabled: false
    })

    DeliveryWorker.new(%{
      "recipient_id" => recipient_id,
      "subject" => "Queued fixture",
      "body" => "Original body",
      "metadata" => %{}
    })
    |> Repo.insert!()

    IO.puts("Seeded baseline assignments, encrypted slots and one pending legacy job.")

  ["verify"] ->
    [%Policy{key: "default"}] = Repo.all(Policy)
    %Recipient{group_id: ^group_id} = Repo.get!(Recipient, recipient_id)

    {:ok, %{"url" => "http://127.0.0.1:4119/verification-fixture"}, 1} =
      Secrets.resolve_for_use("notification_recipient", recipient_id, "address")

    {:ok, %{"secret" => signing_value}, 1} =
      Secrets.resolve_for_use("notification_recipient", recipient_id, "signing_secret")

    true = byte_size(signing_value) == 64

    for {operation, expected_group, status} <- [
          {"fixture.configured", group_id, :active},
          {"fixture.off", nil, :active},
          {"fixture.archived", group_id, :inactive}
        ] do
      %Operation{id: id, notification_group_id: ^expected_group} =
        Repo.get_by!(Operation, operation_id: operation)

      %Resource{authority: :legacy, scope: :platform, group_id: ^expected_group, status: ^status} =
        Repo.get_by!(Resource, source_type: "platform.schedule", source_id: id)
    end

    %Subscription{id: id, notification_group_id: ^group_id, enabled: false} =
      Repo.get_by!(Subscription, operation_id: "fixture.webhook")

    %Resource{authority: :legacy, group_id: ^group_id, status: :inactive} =
      Repo.get_by!(Resource, source_type: "platform.subscription", source_id: id)

    [
      %Oban.Job{
        state: "available",
        args: %{"recipient_id" => ^recipient_id, "body" => "Original body"}
      }
    ] = Repo.all(Oban.Job)

    0 = Repo.aggregate(Contexla.Platform.Notifications.Event, :count)
    0 = Repo.aggregate(Contexla.Platform.Notifications.Delivery, :count)

    IO.puts(
      "Verified four staged assignments, untouched legacy writers, Secrets and pending job. Zero new intents or deliveries."
    )

  _ ->
    raise "Pass seed or verify"
end
