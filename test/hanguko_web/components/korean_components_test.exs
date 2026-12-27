defmodule HangukoWeb.KoreanComponentsTest do
  @moduledoc """
  The `speak_button` markup, which is the whole contract between a page and the
  `Speak` hook in `assets/js/hooks/speak.js`. The hook reads these data
  attributes and nothing else to decide how to pronounce the text, so what is
  and isn't rendered here is what picks a stored clip over synthesis over the
  browser's own voice.
  """
  use ExUnit.Case, async: true

  import HangukoWeb.KoreanComponents
  import Phoenix.LiveViewTest

  alias Hanguko.Content.Item

  @text "안녕하세요"
  @url "/audio/4f/2a/4f2ab1c3.mp3"

  describe "speak_button/1" do
    test "carries the text for the browser to speak" do
      assert [@text] == @text |> button() |> LazyHTML.attribute("data-text")
    end

    test "derives speech text from an item" do
      item = %Item{korean: "ㄱ", kind: :jamo, metadata: %{"example_syllable" => "가"}}

      node =
        render_component(&speak_button/1, %{id: "speak", item: item})
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("button")

      assert ["가"] == LazyHTML.attribute(node, "data-text")
      assert ["Listen to 가"] == LazyHTML.attribute(node, "aria-label")
    end

    test "resolves clip URL from an audio map by text" do
      node =
        render_component(&speak_button/1, %{
          id: "speak",
          text: @text,
          audio: %{@text => @url, "other" => "/other.mp3"}
        })
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("button")

      assert [@url] == LazyHTML.attribute(node, "data-audio")
    end

    test "resolves clip URL from an audio map by item speech text" do
      item = %Item{korean: "ㄱ", kind: :jamo, metadata: %{"example_syllable" => "가"}}

      node =
        render_component(&speak_button/1, %{
          id: "speak",
          item: item,
          audio: %{"가" => @url, "ㄱ" => "/wrong.mp3"}
        })
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("button")

      assert [@url] == LazyHTML.attribute(node, "data-audio")
    end

    test "offers no clip when the audio map does not contain the text" do
      node =
        render_component(&speak_button/1, %{
          id: "speak",
          text: @text,
          audio: %{"other" => "/other.mp3"}
        })
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("button")

      assert [] == LazyHTML.attribute(node, "data-audio")
    end

    test "offers the clip the page already found" do
      assert [@url] == @text |> button(audio: @url) |> LazyHTML.attribute("data-audio")
    end

    test "offers no clip when the page found none" do
      assert [] == @text |> button() |> LazyHTML.attribute("data-audio")
    end

    # "true" rather than a valueless attribute: `dataset.remote` reads one of
    # those as "", which JavaScript treats as false, so the hook would skip
    # straight to browser speech.
    test "asks the server to synthesize when told it may" do
      assert ["true"] == @text |> button(remote: true) |> LazyHTML.attribute("data-remote")
    end

    test "says nothing about the server by default" do
      assert [] == @text |> button() |> LazyHTML.attribute("data-remote")
    end

    test "passes the learner's playback rate through" do
      assert ["0.7"] == @text |> button(rate: 0.7) |> LazyHTML.attribute("data-rate")
    end

    test "raises ArgumentError when neither item nor text is given" do
      assert_raise ArgumentError, ~r/speak_button requires either :item or :text/, fn ->
        render_component(&speak_button/1, %{id: "speak"})
      end
    end

    test "raises ArgumentError when audio is an invalid type" do
      assert_raise ArgumentError, ~r/expected :audio to be a map, string URL, or nil/, fn ->
        render_component(&speak_button/1, %{id: "speak", text: @text, audio: 12345})
      end
    end
  end

  describe "jamo_tile/1" do
    test "resolves clip URL from an audio map by item speech text" do
      item = %Item{
        korean: "ㄱ",
        kind: :jamo,
        metadata: %{"example_syllable" => "가", "name" => "기역"}
      }

      node =
        render_component(&jamo_tile/1, %{
          id: "tile",
          item: item,
          audio: %{"가" => @url}
        })
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("#tile-speak")

      assert ["가"] == LazyHTML.attribute(node, "data-text")
      assert [@url] == LazyHTML.attribute(node, "data-audio")
    end
  end

  defp button(text, assigns \\ []) do
    assigns = Enum.into(assigns, %{id: "speak", text: text})

    render_component(&speak_button/1, assigns)
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("button")
  end
end
