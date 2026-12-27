defmodule Contexla.Platform.Web.Secrets.SecretPicker do
  use Contexla.Platform.Web, :html

  alias Contexla.Platform.Secrets

  @doc """
  Renders a <select> for choosing a secret by name.

  Only lists active (non-disabled) secrets. Returns the secret UUID as the form value.

  Usage:
      <SecretPicker.picker ctx={@current_user_context} field={@form[:secret_id]} label="Credential" />
  """
  attr :ctx, :any, required: true
  attr :field, Phoenix.HTML.FormField, required: true
  attr :label, :string, default: "Secret"
  attr :include_blank, :boolean, default: true

  def picker(assigns) do
    assigns = assign(assigns, :options, Secrets.picker_options(assigns.ctx))

    ~H"""
    <.input
      field={@field}
      type="select"
      label={@label}
      options={if @include_blank, do: [{"— none —", ""}] ++ @options, else: @options}
    />
    """
  end
end
