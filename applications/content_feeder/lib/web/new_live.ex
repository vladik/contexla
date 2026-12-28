defmodule Contexla.Applications.ContentFeeder.Web.NewLive do
  use Contexla.UI.Layout, :live_view

  alias Contexla.Applications.Sdk.Runtime

  @impl true
  def mount(_params, %{"actor_id" => actor_id, "application_id" => application_id}, socket) do
    {:ok,
     socket
     |> assign(:actor_id, actor_id)
     |> assign(:application_id, application_id)
     |> assign(:breadcrumbs, [
       %{label: "Applications", href: "/applications"},
       %{label: "New Instance", href: nil}
     ])
     |> assign(
       :form,
       to_form(%{"icon" => "", "name" => "", "description" => "", "purpose" => ""}, as: :instance)
     )}
  end

  @impl true
  def handle_event("validate", %{"instance" => params}, socket),
    do: {:noreply, assign(socket, :form, to_form(params, as: :instance))}

  def handle_event("create", %{"instance" => params}, socket) do
    attrs = %{
      "application_id" => socket.assigns.application_id,
      "icon" => params["icon"],
      "name" => params["name"],
      "description" => params["description"],
      "config" => %{"purpose" => params["purpose"]}
    }

    case Runtime.create_instance(socket.assigns.actor_id, attrs) do
      {:ok, instance} -> {:noreply, redirect(socket, to: "/applications/#{instance.id}")}
      {:error, _} -> {:noreply, put_flash(socket, :error, "Could not create the instance.")}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <.surface flash={assigns[:flash]}>
      <:header>
        <.header id="new-instance-header" icon="hero-arrow-down-tray">
          Create Content Feeder Instance
          <:subtitle>Pull content from external sources into your CMS automatically.</:subtitle>
        </.header>
      </:header>
      <.panel title="Instance details">
        <.form for={@form} id="new-instance" phx-change="validate" phx-submit="create">
          <.form_layout>
            <.form_section title="Identity">
              <.icon_picker id="instance-icon" name={@form[:icon].name} value={@form[:icon].value} default_icon="hero-arrow-down-tray" />
              <.input field={@form[:name]} label="Name" placeholder="e.g. Newsroom Feeds" required />
              <.input field={@form[:description]} type="textarea" label="Description" rows="2" placeholder="What content sources does this instance manage?" />
            </.form_section>
            <.form_section title="Purpose" description="Describe what this instance feeds and where it delivers content.">
              <.input field={@form[:purpose]} type="textarea" label="Purpose" required rows="3" placeholder="e.g. Pull job listings from the careers API and deliver them to Sitecore nightly." />
            </.form_section>
            <:actions><.button type="submit" variant="primary">Create Instance</.button></:actions>
          </.form_layout>
        </.form>
      </.panel>
    </.surface>
    """
  end
end
