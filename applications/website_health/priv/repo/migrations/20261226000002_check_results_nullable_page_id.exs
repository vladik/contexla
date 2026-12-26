defmodule Contexla.Applications.WebsiteHealth.Repo.Migrations.CheckResultsNullablePageId do
  use Ecto.Migration

  # The original table created page_id with null: false. SSL/cert, DNS, and domain-expiry
  # checks are monitor-level (no page), so they legitimately have no page_id.
  # Dropping NOT NULL while keeping the FK allows NULL (skips FK check) while still
  # enforcing referential integrity when page_id is set.
  def up do
    execute "ALTER TABLE contexla_website_health.check_results ALTER COLUMN page_id DROP NOT NULL"
  end

  def down do
    execute "ALTER TABLE contexla_website_health.check_results ALTER COLUMN page_id SET NOT NULL"
  end
end
