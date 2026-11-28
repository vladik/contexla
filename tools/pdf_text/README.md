# PDF Text Extractor

Contexla platform tool. Downloads a PDF from a URL and extracts its plain
text using `pdftotext` (poppler-utils). Output feeds directly into application
fact extraction pipelines.

## Prerequisites

`pdftotext` must be installed on the machine running this tool:

```bash
# Linux
apt install poppler-utils

# Mac
brew install poppler

# Windows
choco install poppler
```

## Setup

```bash
mix deps.get
mix test
```

## Deployment

This tool runs as an independent OTP application connected to the same
Postgres database as the platform. Oban routes jobs from the `pdf_text`
queue to whichever node has capacity.

The `queue.concurrency` in `tool.json` controls how many PDFs are extracted
in parallel on this node. Increase it if the machine has spare CPU and I/O.

```elixir
# In the platform Oban config:
queues: [pdf_text: 4]
```

## App-side usage

Applications invoke this tool via `Runtime.request_tool/6` and poll for the
result with `Runtime.get_tool_invocation/3`. See the Pattern 3 comments in
the generated `RunWorker` and `Runtime.request_tool/6` docs for the full
orchestration pattern.

```elixir
{:ok, inv} =
  Runtime.request_tool(
    actor_id, instance_id,
    "com.contexla.tool.pdf-text", "0.1.0",
    %{"url" => "https://example.com/document.pdf"}
  )

# Later, after polling:
# inv.output => %{"text" => "...", "character_count" => 4821}
```
