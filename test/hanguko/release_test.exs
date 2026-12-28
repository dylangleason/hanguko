defmodule Hanguko.ReleaseTest do
  use Hanguko.DataCase, async: false

  import ExUnit.CaptureIO
  import Hanguko.ContentFixtures
  import Hanguko.AudioFixtures

  alias Hanguko.Audio.Clip
  alias Hanguko.Fakes.AudioProvider, as: Fake
  alias Hanguko.Release

  setup do
    clean_clip_storage_on_exit()

    deck = deck_fixture()
    item_fixture(deck, korean: "어머니")
    item_fixture(deck, korean: "아버지")

    %{deck: deck}
  end

  describe "generate_audio/0" do
    test "generates clips for the curriculum and prints the result" do
      output = capture_io(fn -> Release.generate_audio() end)

      assert output =~ "Generating 2 clips (6 characters)"
      assert output =~ "2 generated, 0 already stored"
      assert_received {Fake, :synthesize, "어머니", "test-voice"}
      assert_received {Fake, :synthesize, "아버지", "test-voice"}
      assert 2 == Repo.aggregate(Clip, :count)
    end

    test "skips clips that are already stored" do
      clip_fixture("어머니")

      output = capture_io(fn -> Release.generate_audio() end)

      assert output =~ "Generating 1 clips (3 characters)"
      assert output =~ "1 generated, 1 already stored"
      assert_received {Fake, :synthesize, "아버지", "test-voice"}
      refute_received {Fake, :synthesize, "어머니", _}
    end

    test "reports when audio is disabled" do
      put_audio_env(:provider, nil)

      output = capture_io(fn -> Release.generate_audio() end)

      assert output =~ "No audio provider is configured; nothing to generate"
    end

    test "reports failures without raising" do
      put_audio_env(:provider, Hanguko.Fakes.FailingAudioProvider)

      output = capture_io(fn -> Release.generate_audio() end)

      assert output =~ "failed: 어머니"
    end
  end
end
