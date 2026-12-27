defmodule Hanguko.Content.Importer.Loader do
  @moduledoc """
  Loads raw YAML content packs from disk.
  """

  @doc """
  Finds and parses all `*.yml` packs under `path` (recursively).

  Returns `{:ok, raw_packs}` where each entry is `%{file: relative_path, doc: parsed_doc}`,
  or `{:error, messages}` with human-readable error strings.
  """
  def load_dir(path) do
    case path |> Path.join("**/*.yml") |> Path.wildcard() |> Enum.sort() do
      [] ->
        {:error, ["no content packs (*.yml) found in #{path}"]}

      files ->
        files
        |> Enum.map(&load_file(&1, path))
        |> collect()
    end
  end

  defp load_file(file, root) do
    name = Path.relative_to(file, root)

    case YamlElixir.read_from_file(file) do
      {:ok, doc} ->
        {:ok, %{file: name, doc: doc}}

      {:error, %YamlElixir.ParsingError{line: line, column: column, message: message}}
      when is_integer(line) ->
        {:error, ["#{name}:#{line}:#{column}: invalid YAML: #{message}"]}

      {:error, %{message: message}} ->
        {:error, ["#{name}: invalid YAML: #{message}"]}
    end
  end

  defp collect(results) do
    case Enum.flat_map(results, fn
           {:error, errors} -> errors
           {:ok, _} -> []
         end) do
      [] -> {:ok, Enum.map(results, fn {:ok, value} -> value end)}
      errors -> {:error, errors}
    end
  end
end
