# Shared outbound Delivery

Status: Accepted architecture. Implementation pending independent review.
Date: 2027-01-02

Notifications and outbound Webhooks use the same internal Delivery engine. Each owning domain decides what should be sent, constructs the message, authorizes history and redelivery, and checks current destination eligibility. Delivery persists intent and attempts, claims work, executes transport, and applies bounded retries and interruption recovery through Oban.

Delivery records use typed resource and destination references and record the destination revision independently of credential rotation. The platform wires the supported owners explicitly. The shared schema and engine carry no Application or Instance ownership. Notifications retains its Event foreign key through a type-guarded database constraint and supplies the episode correlation for opening uniqueness. Webhooks verifies the originating Run and endpoint before admitting work and verifies endpoint access at dispatch and history lookup. Historical destination IDs survive destination removal.

Both owners use stable delivery identifiers on every retry. Outbound Webhooks retains its signed payload fields and freezes the timestamp across attempts. Current Secrets assignments provide transport credentials. Secret values, URLs and raw upstream errors stay out of Delivery history. Notification payloads remain in Notifications, including the encrypted legacy payloads. Transport acceptance records the receiving transport's response. An interrupted or ambiguous network attempt can still have caused an external effect.

The migration requires all workers and nodes to be stopped. Previously attempted webhook work with an unverifiable outcome is recorded as uncertain. Known retryable responses can continue within the original budget when the destination can be verified. The old delivery records are retained temporarily as sanitized migration evidence and have no runtime writer. Downgrade requires restoring the pre-cutover backup.

The [Notifications implementation plan](../plans/notifications-policies-and-delivery-reliability-implementation-plan.md) records the cutover checks and compatibility limits. Its Phase 6 applies the resource ownership pattern to Artifacts separately.
