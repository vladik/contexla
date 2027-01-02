defmodule Contexla.Platform.Test.Notifications.SchemaTest do
  use Contexla.Platform.Test.Support.DataCase, async: true

  alias Contexla.Platform.Delivery.Record, as: Delivery
  alias Contexla.Platform.Delivery.Attempt, as: DeliveryAttempt
  alias Contexla.Platform.Notifications.{Event, Policy, Resource}

  test "single default is seeded and platform identities are unique despite NULL Instance IDs" do
    assert %Policy{key: "default"} = policy = Repo.get_by!(Policy, key: "default")
    now = DateTime.utc_now()

    attrs = %{
      id: Ecto.UUID.generate(),
      scope: :platform,
      owner_key: "platform",
      source_type: "platform.test",
      source_id: "notifications",
      policy_id: policy.id,
      routing_changed_at: now,
      inserted_at: now,
      updated_at: now
    }

    assert {1, _} = Repo.insert_all(Resource, [attrs])

    assert {0, _} =
             Repo.insert_all(Resource, [%{attrs | id: Ecto.UUID.generate()}],
               on_conflict: :nothing
             )
  end

  test "one opening per episode/destination, while different revisions and attempts are isolated" do
    now = DateTime.utc_now()
    policy = Repo.get_by!(Policy, key: "default")

    resource =
      Repo.insert!(%Resource{
        scope: :platform,
        owner_key: "platform",
        source_type: "platform.test",
        source_id: "notifications",
        policy_id: policy.id,
        routing_changed_at: now
      })

    episode = Ecto.UUID.generate()

    content = %{
      resource_id: resource.id,
      occurrence_key: "open",
      kind: :opening,
      episode_id: episode,
      source_snapshot: %{},
      occurred_at: now,
      accepted_at: now,
      inserted_at: now,
      updated_at: now
    }

    event = Repo.insert!(struct(Event, content))

    assert {0, _} =
             Repo.insert_all(
               Event,
               [
                 Map.merge(
                   content,
                   %{id: Ecto.UUID.generate(), occurrence_key: "another-opening"}
                 )
               ],
               on_conflict: :nothing
             )

    other = Repo.insert!(struct(Event, %{content | occurrence_key: "later", kind: :reminder}))

    attrs = %{
      id: Ecto.UUID.generate(),
      resource_type: "notification_event",
      resource_id: event.id,
      destination_type: "notification_recipient",
      destination_id: Ecto.UUID.generate(),
      destination_revision: "address-1",
      destination_label: "webhook",
      retry_snapshot: %{},
      correlation_id: episode,
      purpose: "opening",
      max_attempts: 3,
      inserted_at: now,
      updated_at: now
    }

    assert {1, _} = Repo.insert_all(Delivery, [attrs])

    assert {0, _} =
             Repo.insert_all(
               Delivery,
               [%{attrs | id: Ecto.UUID.generate(), resource_id: other.id}],
               on_conflict: :nothing
             )

    assert {1, _} =
             Repo.insert_all(Delivery, [
               %{attrs | id: Ecto.UUID.generate(), destination_revision: "address-2"}
             ])

    attempt = %{
      id: Ecto.UUID.generate(),
      delivery_id: attrs.id,
      cycle: 1,
      number: 1,
      origin: :automatic,
      claimed_at: now
    }

    assert {1, _} = Repo.insert_all(DeliveryAttempt, [attempt])

    assert {0, _} =
             Repo.insert_all(DeliveryAttempt, [%{attempt | id: Ecto.UUID.generate()}],
               on_conflict: :nothing
             )
  end
end
