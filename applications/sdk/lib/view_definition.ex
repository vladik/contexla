defmodule Contexla.Applications.Sdk.ViewDefinition do
  @moduledoc """
  A presentation view contributed by an Application, backed by a platform-owned record.

  ViewDefinitions are code-authoritative: they are compiled into the Application package
  and registered through the manifest. The platform owns configured View records, routing,
  publication and access; the Application owns settings, validation, data loading and rendering.
  """

  @enforce_keys [:id, :label, :module]
  defstruct [:id, :label, :module, description: "", allow_public: false]

  @type t :: %__MODULE__{
          id: String.t(),
          label: String.t(),
          module: module(),
          description: String.t(),
          allow_public: boolean()
        }

  def validate(%__MODULE__{} = view) do
    valid? =
      is_binary(view.id) and String.trim(view.id) != "" and
        is_binary(view.label) and String.trim(view.label) != "" and
        is_atom(view.module) and
        is_binary(view.description) and
        is_boolean(view.allow_public)

    if valid?, do: :ok, else: {:error, {:invalid_view_definition, view.id}}
  end
end
