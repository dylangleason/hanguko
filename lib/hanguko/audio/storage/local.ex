defmodule Hanguko.Audio.Storage.Local do
  @moduledoc """
  Implements the storage behavior and writes the audio content to
  a local file system.
  """

  @behaviour Hanguko.Audio.Storage

  @impl true
  def put(path, data, _content_type) do
    fp = full_path(path)

    with :ok <- Path.dirname(fp) |> File.mkdir_p() do
      write_atomically(fp, data)
    end
  end

  defp write_atomically(fp, data) do
    tmp = "#{fp}.#{System.unique_integer([:positive])}.tmp"

    with :ok <- File.write(tmp, data),
         :ok <- File.rename(tmp, fp) do
      :ok
    else
      {:error, reason} ->
        File.rm(tmp)
        {:error, reason}
    end
  end

  @impl true
  def exists?(path) do
    path = full_path(path)
    File.exists?(path) and not File.dir?(path)
  end

  @impl true
  def url(path), do: Hanguko.Audio.config!(:storage_url_prefix) |> Path.join(path)

  @doc """
  Returns the directory clips are written to and served from.

  `HangukoWeb.Endpoint` passes this as an MFA tuple to `Plug.Static`, which
  calls it per request. Endpoint plugs are initialised at compile time, while
  the directory is runtime configuration - in production it comes from
  `AUDIO_DIR` and must be a mounted volume, which no compiled-in path can name.
  """
  def root, do: Hanguko.Audio.config!(:storage_dir)

  @doc """
  Returns the path on disk for a stored clip, under `root/0`.
  """
  def full_path(path) do
    Path.join(root(), path)
  end
end
