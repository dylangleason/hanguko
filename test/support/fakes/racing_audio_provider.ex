defmodule Hanguko.Fakes.RacingAudioProvider do
  @moduledoc false

  @behaviour Hanguko.Audio.Provider

  alias Hanguko.Audio
  alias Hanguko.AudioFixtures

  @content_type "audio/mpeg"

  @impl true
  def name, do: "racing"

  @impl true
  def synthesize(text, voice) do
    text = Audio.canonical(text)

    AudioFixtures.clip_fixture(text, provider: __MODULE__, voice: voice, byte_size: 0)

    {:ok, %{data: :crypto.hash(:sha256, text), content_type: @content_type}}
  end
end
