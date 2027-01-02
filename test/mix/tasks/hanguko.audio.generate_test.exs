defmodule Mix.Tasks.Hanguko.Audio.GenerateTest do
  # `Mix.shell/1` and the audio config are global, so this file can't run
  # alongside anything else.
  use Hanguko.DataCase, async: false

  import Hanguko.ContentFixtures
  import Hanguko.AudioFixtures

  alias Hanguko.Audio
  alias Hanguko.Audio.Clip
  alias Hanguko.Audio.Storage.Local
  alias Hanguko.Fakes.AudioProvider, as: Fake
  alias Mix.Tasks.Hanguko.Audio.Generate

  setup do
    shell = Mix.shell()
    Mix.shell(Mix.Shell.Process)
    on_exit(fn -> Mix.shell(shell) end)
    clean_clip_storage_on_exit()

    deck = deck_fixture()
    item_fixture(deck, korean: "어머니")
    item_fixture(deck, korean: "아버지")

    %{deck: deck}
  end

  describe "run/1 --dry-run" do
    test "reports what it would generate and synthesizes nothing" do
      Generate.run(["--dry-run"])

      assert_received {:mix_shell, :info, [message]}
      assert message =~ "2"
      assert message =~ "6"

      refute_received {Fake, :synthesize, _, _}
      assert 0 == Repo.aggregate(Clip, :count)
    end

    test "counts only the texts that have no clip yet" do
      clip_fixture("어머니")

      Generate.run(["--dry-run"])

      assert_received {:mix_shell, :info, [message]}
      assert message =~ "1"
    end
  end

  describe "run/1" do
    test "generates a clip for every text the curriculum speaks" do
      Generate.run([])

      assert_received {Fake, :synthesize, "어머니", "test-voice"}
      assert_received {Fake, :synthesize, "아버지", "test-voice"}
      assert 2 == Repo.aggregate(Clip, :count)
    end

    test "reports the plan before the result" do
      Generate.run([])

      assert_received {:mix_shell, :info, [plan]}
      assert_received {Fake, :synthesize, _, _}
      assert_received {:mix_shell, :info, [result]}

      assert plan =~ "2"
      assert result =~ "2"
    end

    test "generates nothing on a second run" do
      Generate.run([])
      Generate.run([])

      assert 2 == Repo.aggregate(Clip, :count)
    end

    test "speaks a jamo item as its example syllable" do
      deck = deck_fixture(kind: :hangeul)
      item_fixture(deck, korean: "ㅐ", kind: :jamo, metadata: %{"example_syllable" => "애"})

      Generate.run([])

      assert_received {Fake, :synthesize, "애", _}
      refute_received {Fake, :synthesize, "ㅐ", _}
    end

    test "generates a clip for every dialogue line in its speaker's voice" do
      deck = deck_fixture()

      dialogue_fixture(deck,
        slug: "market-chat",
        speakers: %{
          "minsu" => %{"name" => "민수", "voice" => "voice-a"},
          "yeseul" => %{"name" => "예슬", "voice" => "voice-b"}
        },
        lines: [
          %{"speaker" => "minsu", "korean" => "안녕하세요!", "translation" => nil},
          %{"speaker" => "yeseul", "korean" => "반갑습니다.", "translation" => nil}
        ]
      )

      Generate.run([])

      # Each line is spoken by the voice its speaker's Voice Mapping declares,
      # not the configured default.
      assert_received {Fake, :synthesize, "안녕하세요!", "voice-a"}
      assert_received {Fake, :synthesize, "반갑습니다.", "voice-b"}
      refute_received {Fake, :synthesize, "안녕하세요!", "test-voice"}
    end

    test "raises when audio is disabled" do
      put_audio_env(:provider, nil)

      assert_raise Mix.Error, fn -> Generate.run([]) end
    end

    test "raises after reporting a clip that failed" do
      put_audio_env(:provider, Hanguko.Fakes.FailingAudioProvider)

      assert_raise Mix.Error, fn -> Generate.run([]) end

      assert_received {:mix_shell, :error, [failure]}
      assert failure =~ "어머니"
    end
  end

  describe "run/1 --verify" do
    test "re-synthesizes a clip whose audio has gone missing" do
      clip = clip_fixture("어머니")

      Generate.run(["--verify"])

      assert_received {Fake, :synthesize, "어머니", "test-voice"}
      assert {:ok, _} = clip.storage_path |> Local.full_path() |> File.read()
    end

    test "reports how many it repaired" do
      clip_fixture("어머니")

      Generate.run(["--verify"])

      assert_received {:mix_shell, :info, [message]}
      assert message =~ "1"
    end

    test "leaves a clip whose audio is there alone" do
      Generate.run([])

      # drain the generation, so what's left in the mailbox is verify's doing
      assert_received {Fake, :synthesize, "어머니", _}
      assert_received {Fake, :synthesize, "아버지", _}

      Generate.run(["--verify"])

      refute_received {Fake, :synthesize, _, _}
    end

    test "does not generate anything new" do
      Generate.run(["--verify"])

      assert 0 == Repo.aggregate(Clip, :count)
      refute_received {Fake, :synthesize, _, _}
    end

    # A dialogue line's clip is keyed by its speaker's voice, not the
    # configured default, so --verify has to repair it in the voice it
    # records - otherwise the line falls back to browser speech forever.
    test "re-synthesizes a dialogue line's clip in its speaker's voice" do
      deck = deck_fixture()

      dialogue_fixture(deck,
        slug: "market-chat",
        speakers: %{"yeseul" => %{"name" => "예슬", "voice" => "voice-b"}},
        lines: [%{"speaker" => "yeseul", "korean" => "반갑습니다.", "translation" => nil}]
      )

      Generate.run([])

      # Drain the first run, then make the clip's file vanish while its row
      # stays: only --verify can notice that.
      assert_received {Fake, :synthesize, "반갑습니다.", "voice-b"}

      path =
        "반갑습니다."
        |> Audio.clip_key(voice: "voice-b")
        |> Audio.storage_path("audio/mpeg")
        |> Local.full_path()

      File.rm!(path)

      Generate.run(["--verify"])

      assert_received {Fake, :synthesize, "반갑습니다.", "voice-b"}
      assert {:ok, _} = path |> File.read()
    end
  end

  test "rejects an unknown switch" do
    assert_raise OptionParser.ParseError, fn -> Generate.run(["--nope"]) end
  end
end
