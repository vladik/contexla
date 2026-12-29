defmodule Contexla.Cli.Output do
  @moduledoc "Terminal output helpers. Owl-based when TTY is attached; plain text otherwise."

  def step(label, status \\ :info) do
    if tty?() and owl_available?() do
      Owl.IO.puts(Owl.Data.tag(label, step_color(status)))
    else
      IO.puts(format_step_plain(label, status))
    end
  end

  def print(text), do: IO.puts(text)

  def error(text) do
    if tty?() and owl_available?(),
      do: Owl.IO.puts(Owl.Data.tag("Error: #{text}", :red)),
      else: IO.puts("Error: #{text}")
  end

  def success(text) do
    if tty?() and owl_available?(),
      do: Owl.IO.puts(Owl.Data.tag("OK: #{text}", :green)),
      else: IO.puts("OK: #{text}")
  end

  def prompt(label, default \\ nil) do
    if tty?() do
      Owl.IO.input(label: label, default: default)
    else
      raise "Cannot prompt for input in non-TTY mode"
    end
  end

  def prompt_secret(label) do
    if tty?() do
      Owl.IO.input(label: label, secret: true)
    else
      raise "Cannot prompt for secret in non-TTY mode"
    end
  end

  # ---------------------------------------------------------------------------
  # Private
  # ---------------------------------------------------------------------------

  defp tty? do
    match?({:ok, _}, :io.columns())
  end

  defp owl_available?, do: Code.ensure_loaded?(Owl.IO)

  defp step_color(:ok), do: :green
  defp step_color(:error), do: :red
  defp step_color(:warn), do: :yellow
  defp step_color(_), do: :cyan

  defp format_step_plain(label, :ok), do: "OK: #{label}"
  defp format_step_plain(label, :error), do: "ERROR: #{label}"
  defp format_step_plain(label, :warn), do: "WARN: #{label}"
  defp format_step_plain(label, _), do: ">> #{label}"
end
