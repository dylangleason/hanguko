defmodule HangukoWeb.StudyComponentsTest do
  @moduledoc """
  Tests for study session UI components: flashcards, cloze sentences,
  answer comparison, queue counts, rating buttons, and session completion.
  """
  use ExUnit.Case, async: true

  import HangukoWeb.StudyComponents
  import Phoenix.LiveViewTest

  alias Hanguko.Content.Item

  describe "card_key/1" do
    test "formats a stable key from item id and template" do
      assert "42-recall" == card_key(%{item: %Item{id: 42}, template: :recall})
      assert "10-cloze" == card_key(%{item: %Item{id: 10}, template: :cloze})
    end
  end

  describe "cloze_sentence/1" do
    test "renders a blank line when unrevealed" do
      item = %Item{korean: "한국에 가고 싶어요.", cloze: "고 싶어요"}

      node =
        render_component(&cloze_sentence/1, %{item: item})
        |> LazyHTML.from_fragment()

      text = LazyHTML.text(node)
      assert text =~ "한국에 가"
      refute text =~ "고 싶어요"
      assert [_span] = LazyHTML.query(node, "span.border-b-2") |> Enum.to_list()
      assert [] == LazyHTML.query(node, "mark") |> Enum.to_list()
    end

    test "highlights the grammar point when revealed" do
      item = %Item{korean: "한국에 가고 싶어요.", cloze: "고 싶어요"}

      node =
        render_component(&cloze_sentence/1, %{item: item, reveal: true})
        |> LazyHTML.from_fragment()

      assert "고 싶어요" == LazyHTML.text(LazyHTML.query(node, "mark"))
    end

    test "falls back to plain Korean text when item has no cloze markup" do
      item = %Item{korean: "안녕하세요"}

      node =
        render_component(&cloze_sentence/1, %{item: item, reveal: true})
        |> LazyHTML.from_fragment()

      assert "안녕하세요" == LazyHTML.text(node) |> String.trim()
      assert [] == LazyHTML.query(node, "mark") |> Enum.to_list()
    end

    test "accepts a custom class" do
      item = %Item{korean: "한국에 가고 싶어요.", cloze: "고 싶어요"}

      node =
        render_component(&cloze_sentence/1, %{item: item, class: "text-lg"})
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("span[lang='ko']")

      assert ["text-lg"] == LazyHTML.attribute(node, "class")
    end

    test "accepts a custom mark_class" do
      item = %Item{korean: "한국에 가고 싶어요.", cloze: "고 싶어요"}

      node =
        render_component(&cloze_sentence/1, %{item: item, reveal: true, mark_class: "px-0.5"})
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("mark")

      assert ["rounded bg-primary/15 text-primary px-0.5"] == LazyHTML.attribute(node, "class")
    end
  end

  describe "answer_result/1" do
    test "renders wrong answer with diff and letter notes" do
      answer = %{
        typed: "사가",
        verdict: :wrong,
        diff: [
          {:eq, "사"},
          {:sub, "가", "과", [{:medial, "ㅏ", "ㅘ"}]}
        ]
      }

      node =
        render_component(&answer_result/1, %{answer: answer})
        |> LazyHTML.from_fragment()

      assert ["wrong"] ==
               LazyHTML.attribute(LazyHTML.query(node, "#answer-result"), "data-verdict")

      assert LazyHTML.text(LazyHTML.query(node, "#answer-diff")) =~ "사가"
      assert LazyHTML.text(LazyHTML.query(node, "#answer-letters")) =~ "vowel ㅘ, not ㅏ"
    end

    test "renders spacing hint when answer had wrong spacing" do
      answer = %{
        typed: "사과 해요",
        verdict: :spacing,
        diff: [{:eq, "사과해요"}]
      }

      node =
        render_component(&answer_result/1, %{answer: answer})
        |> LazyHTML.from_fragment()

      assert ["spacing"] ==
               LazyHTML.attribute(LazyHTML.query(node, "#answer-result"), "data-verdict")

      text = LazyHTML.text(node)
      assert text =~ "Correct"
      assert text =~ "Mind the spacing"
      assert text =~ "사과 해요"
    end

    test "renders correct indicator when answer was right" do
      answer = %{
        typed: "사과",
        verdict: :correct,
        diff: [{:eq, "사과"}]
      }

      node =
        render_component(&answer_result/1, %{answer: answer})
        |> LazyHTML.from_fragment()

      assert ["correct"] ==
               LazyHTML.attribute(LazyHTML.query(node, "#answer-result"), "data-verdict")

      assert LazyHTML.text(node) =~ "Correct"
    end
  end

  describe "session_done/1" do
    @settings %Hanguko.SRS.Settings{daily_new_limit: 20, daily_review_limit: 100}

    test "renders summary stats when cards were reviewed" do
      session = %{
        reviewed: 10,
        ratings: %{1 => 2, 2 => 1, 3 => 5, 4 => 2},
        duration_ms: 180_000
      }

      limits = %{new_limit_reached: false, review_limit_reached: false}

      node =
        render_component(&session_done/1, %{
          session: session,
          next_learning_due: nil,
          has_decks: true,
          limits: limits,
          settings: @settings
        })
        |> LazyHTML.from_fragment()

      assert LazyHTML.text(LazyHTML.query(node, "h1")) =~ "Nice work!"
      stats = LazyHTML.text(LazyHTML.query(node, "#session-stats"))
      assert stats =~ "10"
      assert stats =~ "80%"
      assert stats =~ "3"
    end

    test "renders limit notice when daily limit stopped session" do
      session = %{reviewed: 0, ratings: %{1 => 0, 2 => 0, 3 => 0, 4 => 0}, duration_ms: 0}
      limits = %{new_limit_reached: true, review_limit_reached: false}

      node =
        render_component(&session_done/1, %{
          session: session,
          next_learning_due: nil,
          has_decks: true,
          limits: limits,
          settings: @settings
        })
        |> LazyHTML.from_fragment()

      assert LazyHTML.text(LazyHTML.query(node, "h1")) =~ "Daily limit reached"
      assert [_] = LazyHTML.query(node, "#limit-notice") |> Enum.to_list()
    end

    test "prompts learner to browse decks when enrolled in none" do
      session = %{reviewed: 0, ratings: %{1 => 0, 2 => 0, 3 => 0, 4 => 0}, duration_ms: 0}
      limits = %{new_limit_reached: false, review_limit_reached: false}

      node =
        render_component(&session_done/1, %{
          session: session,
          next_learning_due: nil,
          has_decks: false,
          limits: limits,
          settings: @settings
        })
        |> LazyHTML.from_fragment()

      assert LazyHTML.text(LazyHTML.query(node, "h1")) =~ "Pick something to study"
      assert ["/decks"] == LazyHTML.attribute(LazyHTML.query(node, "a"), "href")
    end
  end

  describe "flashcard/1" do
    @settings %Hanguko.SRS.Settings{
      tts_rate: 1.0,
      show_romanization: true,
      typed_answers: false
    }

    test "renders recognition card front and revealed back" do
      item = %Item{
        id: 1,
        deck_id: 10,
        korean: "사과",
        meaning: "apple",
        romanization: "sagwa",
        metadata: %{}
      }

      entry = %{item: item, template: :recognition}

      # Front
      node =
        render_component(&flashcard/1, %{
          entry: entry,
          revealed: false,
          settings: @settings,
          audio: %{},
          remote: false,
          deck_title: "Food"
        })
        |> LazyHTML.from_fragment()

      assert LazyHTML.text(LazyHTML.query(node, "#card-front")) =~ "사과"
      assert LazyHTML.text(LazyHTML.query(node, "#card-deck")) =~ "Food"
      assert [] == LazyHTML.query(node, "#card-answer") |> Enum.to_list()

      # Back
      revealed_node =
        render_component(&flashcard/1, %{
          entry: entry,
          revealed: true,
          settings: @settings,
          audio: %{},
          remote: false,
          deck_title: "Food"
        })
        |> LazyHTML.from_fragment()

      back_text = LazyHTML.text(LazyHTML.query(revealed_node, "#card-answer"))
      assert back_text =~ "apple"
      assert back_text =~ "sagwa"
    end

    test "renders cloze card front and revealed back" do
      item = %Item{
        id: 2,
        deck_id: 20,
        korean: "한국에 가고 싶어요.",
        meaning: "I want to go to Korea.",
        cloze: "고 싶어요",
        metadata: %{}
      }

      entry = %{item: item, template: :cloze}

      node =
        render_component(&flashcard/1, %{
          entry: entry,
          revealed: false,
          settings: @settings,
          audio: %{},
          remote: false
        })
        |> LazyHTML.from_fragment()

      front_text = LazyHTML.text(LazyHTML.query(node, "#card-front"))
      assert front_text =~ "한국에 가"
      assert front_text =~ "I want to go to Korea."
      refute front_text =~ "고 싶어요"

      revealed_node =
        render_component(&flashcard/1, %{
          entry: entry,
          revealed: true,
          settings: @settings,
          audio: %{},
          remote: false
        })
        |> LazyHTML.from_fragment()

      assert "고 싶어요" == LazyHTML.text(LazyHTML.query(revealed_node, "#card-answer mark"))
    end

    test "renders recall card with typed form when enabled" do
      item = %Item{
        id: 3,
        deck_id: 30,
        korean: "물",
        meaning: "water",
        romanization: "mul",
        metadata: %{}
      }

      entry = %{item: item, template: :recall}
      form = Phoenix.Component.to_form(%{"text" => ""}, as: :answer)

      node =
        render_component(&flashcard/1, %{
          entry: entry,
          revealed: false,
          settings: @settings,
          audio: %{},
          remote: false,
          typed: true,
          answer_form: form
        })
        |> LazyHTML.from_fragment()

      assert LazyHTML.text(LazyHTML.query(node, "#card-front")) =~ "water"
      assert [_form] = LazyHTML.query(node, "#answer-form") |> Enum.to_list()
      assert [_input] = LazyHTML.query(node, "#answer-input") |> Enum.to_list()
    end
  end
end
