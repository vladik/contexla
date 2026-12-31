defmodule Contexla.Platform.Repo.Migrations.OnePendingAssistantPerSession do
  use Ecto.Migration

  def change do
    create unique_index(
             :intelligence_turns,
             [:agent_session_id],
             where: "role = 'assistant' AND status = 'pending'",
             name: :intelligence_turns_one_pending_assistant_per_session
           )
  end
end
