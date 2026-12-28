defmodule Hanguko.AudioFixtures do
  @moduledoc """
  Test helpers for inserting audio clips directly, without synthesizing them.
  """

  alias Hanguko.Audio
  alias Hanguko.Audio.Clip
  alias Hanguko.Repo

  @doc """
  Inserts a clip for `text`, keyed with `Hanguko.Audio.clip_key/2` under the
  test configuration, so `Hanguko.Audio` finds it as if it had been
  synthesized. `attrs` overrides the defaults. Returns the inserted
  `Hanguko.Audio.Clip`.
  """
  def clip_fixture(text, attrs \\ %{}) do
    {provider, attrs} = pop_attr!(attrs, :provider)
    {voice, attrs} = pop_attr!(attrs, :voice)

    # Keyed with the provider and voice this row claims, not the configured
    # ones: a row saying "google" while carrying the test provider's key is a
    # trap for any test that looks a clip up by key.
    key = Audio.clip_key(text, provider: provider, voice: voice)
    storage_path = Audio.storage_path(key, "audio/mpeg")

    %Clip{
      key: key,
      text: Audio.canonical(text),
      # byte_size should actually be audio for real, non test
      # data. just use text here as the input since it doesn't really
      # matter for the fixture
      byte_size: byte_size(text),
      characters: String.length(Hanguko.Audio.canonical(text)),
      provider: provider.name(),
      voice: voice,
      storage_path: storage_path,
      content_type: "audio/mpeg",
      source: :batch
    }
    |> struct(Map.new(attrs))
    |> Repo.insert!()
  end

  defp pop_attr!(attrs, value) do
    Map.pop_lazy(Map.new(attrs), value, fn ->
      Application.fetch_env!(:hanguko, Hanguko.Audio) |> Keyword.fetch!(value)
    end)
  end

  @doc """
  Temporarily sets an application environment value for `Hanguko.Audio` during
  a test, restoring the original value on exit.
  """
  def put_audio_env(key, value) do
    audio = Application.fetch_env!(:hanguko, Hanguko.Audio)
    Application.put_env(:hanguko, Hanguko.Audio, Keyword.put(audio, key, value))
    ExUnit.Callbacks.on_exit(fn -> Application.put_env(:hanguko, Hanguko.Audio, audio) end)
  end

  @doc """
  Registers an `on_exit` callback to clean up all storage files for clips
  currently in the database.
  """
  def clean_clip_storage_on_exit do
    ExUnit.Callbacks.on_exit(fn ->
      for %Clip{storage_path: path} <- Repo.all(Clip) do
        path |> Audio.Storage.Local.full_path() |> File.rm_rf!()
      end
    end)
  end
end
