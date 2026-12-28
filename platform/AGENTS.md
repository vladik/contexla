# Platform — implementation conventions

Contexla is an OTP platform. Phoenix and LiveView provide the authenticated web
interface; they are not the product boundary. Apply Phoenix conventions only
where they align with Contexla's architecture — when they conflict, Contexla
wins.

Follow the repository-wide module naming and placement contract in
`../docs/development/module-naming.md`. New platform modules use the
`Contexla.Platform.*` namespace; platform tests use
`Contexla.Platform.Test.*`. Existing shorter namespaces are transitional and
must not be used as precedent.

Run `mix precommit` before finishing a change. Fix compilation errors and
regressions introduced by the change. Report pre-existing failures rather than
fixing unrelated issues; note them in the completion report as pre-existing.
If the approved plan explicitly defers operational verification, say so rather
than skipping it silently.

## Contexla-specific boundaries

- There is no public user registration or public magic-link login. Accounts are
  provisioned through authenticated administration; the first administrator is
  created with `mix contexla.admin.bootstrap`.
- Platform routes require `:require_authenticated` and
  `:require_password_change_completed`. Account settings require only
  `:require_authenticated` so a bootstrapped administrator can replace the
  temporary password.
- Context functions receive `current_user_context` (`%UserContext{}`) as their
  first argument. One installation represents one organization; `UserContext`
  identifies the actor and their authorization context, not a tenant.
- Installed package definitions are code-authoritative. Do not add dynamic
  package installation before an explicit product decision.
- Application Instances persist configuration and pin the installed Application
  version; they do not duplicate Application code.
- Bundled Tool definitions are code-authoritative; PostgreSQL mirrors them for
  discovery and audit.
- Applications request exact Tool identities through `Contexla.Platform.Tools`
  via the Application SDK. Do not call Tool entrypoints directly from
  Application code or workers.
- A changed Tool contract or implementation requires a new version; catalog
  synchronization rejects same-version definition drift.
- Concrete Applications are not platform dependencies. They contribute surfaces,
  operations, migrations, and runtime code through the Application SDK and use
  only the bounded service modules supplied through `ApplicationSDK.Runtime`.

## Auth conventions

- The plug is `:fetch_current_user_context`; the socket assign is
  `@current_user_context` (a `%Contexla.Platform.Identity.UserContext{}`
  struct). Never use `@current_scope` or `@current_user` — these are generated
  Phoenix names, not Contexla's.
- Access the current user as `@current_user_context.user` in templates.
- The router has three authenticated live sessions — choose the right one:
  - `:require_authenticated_user` — account settings only. The user has
    authenticated but may not have completed a password change.
  - `:platform` — normal authenticated platform functionality. Use this for
    all standard Application, Connection, Notification, and agent routes.
  - `:installation_admin` — administrator-only. Requires the `:require_admin`
    plug. Use this for `/admin`, `/secrets`, `/browsing`, and `/operations`
    routes.

  Standard platform route (most common case):
  ```elixir
  # scope "/", Contexla.Platform.Web do
  #   pipe_through [:browser, :require_authenticated_user, :require_password_change_completed]
  live_session :platform,
    on_mount: [
      {Contexla.Platform.Web.UserAuth, :require_authenticated},
      {Contexla.Platform.Web.UserAuth, :assign_navigation}
    ] do
    live "/your/route", YourLive, :index
  end
  ```

  Admin-only route:
  ```elixir
  # scope "/", Contexla.Platform.Web do
  #   pipe_through [:browser, :require_authenticated_user,
  #                 :require_password_change_completed, :require_admin]
  live_session :installation_admin,
    on_mount: [
      {Contexla.Platform.Web.UserAuth, :require_admin},
      {Contexla.Platform.Web.UserAuth, :assign_navigation}
    ] do
    live "/admin/your-route", Admin.YourLive, :index
  end
  ```
- Pass `current_user_context={@current_user_context}` to `<Layouts.app>`:
  ```heex
  <Layouts.app flash={@flash} current_user_context={@current_user_context}
               current_path={@current_path} instances={@instances}>
    ...
  </Layouts.app>
  ```

## UI components

- `core_components.ex` has been deleted. Use `contexla_ui_kit` for shared
  components (buttons, inputs, modals, tables, forms) and `contexla_ui_layout`
  for the authenticated shell and page layouts.
- `<.flash_group>` must not appear outside `layouts.ex`.
- Shared route-independent components belong in `contexla_ui_kit`; Applications
  must never depend on `Contexla.Platform.Web`.

## Secrets and credentials

- Access credentials through `Contexla.Platform.Secrets` — never read raw
  `EncryptedMap` values directly.
- `Secrets.resolve_for_use/3` is for execution paths only; it takes a resource
  kind, resource ID, and slot name — not an opaque UUID from outside the domain.
- `Secrets.picker_options/1` returns `[{name, id}]` tuples for admin UI
  `<select>` elements.
- Never include resolved secret values in logs, job args, LiveView assigns, or
  operation inputs.

## Elixir guidelines

- Elixir lists do not support index access via `[]`. Use `Enum.at/2` or pattern
  matching instead.
- Variables are immutable; rebind the result of `if`/`case`/`cond` expressions:
  ```elixir
  socket = if connected?(socket), do: assign(socket, :val, val), else: socket
  ```
- Never nest multiple modules in the same file.
- Never use `map[key]` on structs — structs do not implement `Access` by
  default. Use `struct.field` or `Ecto.Changeset.get_field/2`.
- Never use `String.to_atom/1` on user input.
- Predicate names end with `?`; names starting with `is_` are for guards only.
- OTP primitives require names in child specs:
  `{DynamicSupervisor, name: MyApp.MySup}`.
- Use `Task.async_stream/3` with `timeout: :infinity` for concurrent
  enumeration with back-pressure.

## Mix and test guidelines

- Run specific tests with `mix test test/my_test.exs`; run previously-failed
  tests with `mix test --failed`.
- Use `start_supervised!/1` to start processes in tests; it guarantees cleanup.
- Avoid `Process.sleep/1`. To wait for a process to exit, use `Process.monitor`
  and `assert_receive {:DOWN, ^ref, :process, ^pid, :normal}`. To synchronize
  before the next call, use `:sys.get_state/1`.

## Ecto guidelines

- Preload associations in queries when they are accessed in templates.
- Schema fields always use `:string` for text columns, not `:text`.
- `validate_number/2` does not support `:allow_nil` — it is not needed.
- Use `Ecto.Changeset.get_field/2` to read changeset fields.
- Fields set programmatically (e.g., `user_id`) must not appear in `cast`.
- Generate migrations with `mix ecto.gen.migration name_using_underscores`.

## Phoenix and LiveView guidelines

- Always begin LiveView templates with `<Layouts.app ...>`.
- Do not use deprecated `live_redirect`/`live_patch`; use `<.link navigate=…>`
  and `<.link patch=…>` in templates, `push_navigate` and `push_patch` in
  LiveViews.
- Never use `phx-update="append"` or `phx-update="prepend"`. Use LiveView
  streams for all collections.
- Streams require `phx-update="stream"` and a DOM id on the parent element:
  ```heex
  <div id="items" phx-update="stream">
    <div :for={{id, item} <- @streams.items} id={id}>{item.name}</div>
  </div>
  ```
- Streams are not enumerable. To filter, re-fetch and re-stream with
  `reset: true`.
- Always use `to_form/2` and `<.form for={@form}>` with `<.input field=…>`.
  Never pass a changeset directly to `<.form>`.
- HEEx interpolation: use `{...}` in attributes and plain tag bodies; use
  `<%= ... %>` for block constructs (`if`, `case`, `for`) in tag bodies.
- HEEx class attributes use list syntax: `class={["base-class", @flag && "extra"]}`.
- Use HEEx comments: `<%!-- comment --%>`.
- When a JS hook manages its own DOM, set `phx-update="ignore"` on the element.
  Always provide a unique DOM id alongside `phx-hook`.
- Inline hook scripts use `:type={Phoenix.LiveView.ColocatedHook}` and names
  starting with `.`; never write raw `<script>` tags in HEEx.

## Phoenix router

- `scope` blocks in the router automatically alias modules within them. No
  manual alias is needed inside a scope.
- `Phoenix.View` is not included with Phoenix; do not use it.
