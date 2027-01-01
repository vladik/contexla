defmodule Contexla.Platform.Intelligence.ContextAssembler do
  @moduledoc """
  Assembles a system prompt for an LLM agent session.

  Combines:
  - Platform capabilities overview
  - Skills text from Application instances visible to the ctx
  - Skills text from registered Tool packages
  - Registered Connector capabilities and skills
  - Optional focused instance context
  """

  alias Contexla.Platform.{Applications, BundleRegistry}
  alias Contexla.Platform.Identity.UserContext

  @doc """
  Builds a system prompt string for a new agent session.

  Options:
  - `:instance` — an `ApplicationInstance` to highlight as the current context
  """
  @spec build(UserContext.t(), keyword()) :: String.t()
  def build(%UserContext{} = ctx, opts \\ []) do
    focused_instance = Keyword.get(opts, :instance)

    [
      platform_section(),
      applications_section(ctx, focused_instance),
      tools_section(),
      connectors_section()
    ]
    |> Enum.reject(&(&1 == ""))
    |> Enum.join("\n\n")
  end

  defp platform_section do
    """
    You are an AI agent operating within the Contexla platform.
    Contexla installs and runs trusted Application packages (such as Content Feeder, Uptime Monitor) \
    backed by Tool packages (such as HTML Parser).

    TOOL USE RULES — follow these strictly:
    1. When the user asks for information you can retrieve with a tool, use the appropriate read-only tool once the target is clear.
    2. When the user asks to perform an action (create, update, delete, trigger a run, etc.), use the appropriate tool once the target is clear.
    3. Never respond with "you can use function X" or "the function X will do Y" — just invoke the function.
    4. After getting tool results, summarise them in plain language for the user.
    5. Confirm before taking irreversible actions (delete, archive).
    6. For tools that require an instance_id, use the ID of the explicitly identified Application Instance.
       If the ID is unknown, call contexla__list_instances to resolve it.
       If more than one Instance matches or the intended Instance is unclear, ask the user which Instance they mean before calling the operation. Refer to Instances by name and never guess.
    """
  end

  defp applications_section(ctx, focused_instance) do
    instances = Applications.list_instances(ctx)

    entries =
      Enum.flat_map(instances, fn instance ->
        case BundleRegistry.fetch_application(instance.application_id) do
          {:ok, definition} ->
            label =
              if focused_instance && focused_instance.id == instance.id,
                do: "#{instance.name} [current] (#{instance.application_id})",
                else: "#{instance.name} (#{instance.application_id})"

            skills = String.trim(definition.skills || "")

            entry =
              if skills != "",
                do: "### #{label}\n#{skills}",
                else: "### #{label}"

            [entry]

          _ ->
            []
        end
      end)

    if entries == [],
      do: "",
      else: "## Installed Application Instances\n\n" <> Enum.join(entries, "\n\n")
  end

  defp tools_section do
    definitions = BundleRegistry.tools()

    entries =
      Enum.map(definitions, fn definition ->
        skills = String.trim(definition.skills || "")

        if skills != "",
          do: "### #{definition.name} (#{definition.id})\n#{skills}",
          else: "### #{definition.name} (#{definition.id})"
      end)

    if entries == [],
      do: "",
      else: "## Available Tools\n\n" <> Enum.join(entries, "\n\n")
  end

  defp connectors_section do
    definitions = BundleRegistry.connectors()

    entries =
      Enum.map(definitions, fn definition ->
        caps = Enum.map_join(definition.capabilities, ", ", &to_string/1)
        skills = String.trim(definition.skills || "")

        header =
          "### #{definition.name} (key: #{definition.connector_key}, capabilities: #{caps})"

        if skills != "",
          do: "#{header}\n#{skills}",
          else: header
      end)

    if entries == [],
      do: "",
      else: "## Available Connectors\n\n" <> Enum.join(entries, "\n\n")
  end
end
