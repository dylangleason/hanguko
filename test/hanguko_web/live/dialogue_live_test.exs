defmodule HangukoWeb.DialogueLiveTest do
  use HangukoWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Hanguko.AudioFixtures
  import Hanguko.ContentFixtures
  import Hanguko.SRSFixtures

  alias Hanguko.Audio.Storage.Local
  alias Hanguko.{Progress, SRS}

  @speakers %{
    "minsu" => %{"name" => "민수", "voice" => "voice-a"},
    "yeseul" => %{"name" => "예슬", "voice" => "voice-b"}
  }

  setup do
    deck = deck_fixture(title: "Food Deck", slug: "food-deck")

    dialogue =
      dialogue_fixture(deck,
        slug: "market-chat",
        title: "Market Chat",
        title_ko: "시장 대화",
        speakers: @speakers,
        lines: [
          %{
            "speaker" => "minsu",
            "korean" => "안녕하세요! 과일을 드릴까요?",
            "translation" => "Hello! Shall I offer you some fruit?"
          },
          %{
            "speaker" => "yeseul",
            "korean" => "네, 사과 한 킬로 주세요.",
            "translation" => "Yes, please give me one kilo of apples."
          },
          %{"speaker" => "minsu", "korean" => "여기 있습니다.", "translation" => "Here you are."}
        ]
      )

    %{deck: deck, dialogue: dialogue}
  end

  describe "show dialogue" do
    test "displays the dialogue title, deck link, and every line", %{
      conn: conn,
      deck: deck,
      dialogue: dialogue
    } do
      {:ok, view, _html} = live(conn, ~p"/dialogues/#{dialogue.slug}")

      assert has_element?(view, "#dialogue-content")
      assert has_element?(view, "#dialogue-title", "Market Chat")
      assert has_element?(view, "#dialogue-title-ko", "시장 대화")
      assert has_element?(view, "#dialogue-line-0", "안녕하세요! 과일을 드릴까요?")
      assert has_element?(view, "#dialogue-line-1", "네, 사과 한 킬로 주세요.")
      assert has_element?(view, "#dialogue-line-2", "여기 있습니다.")
      assert has_element?(view, "#back-to-deck[href='/decks/#{deck.slug}']")
    end

    test "navigates back to the deck from the dialogue view", %{
      conn: conn,
      deck: deck,
      dialogue: dialogue
    } do
      {:ok, view, _html} = live(conn, ~p"/dialogues/#{dialogue.slug}")

      view
      |> element("#back-to-deck")
      |> render_click()

      assert_redirect(view, ~p"/decks/#{deck.slug}")
    end

    test "each line wears its speaker's badge", %{conn: conn, dialogue: dialogue} do
      {:ok, view, _html} = live(conn, ~p"/dialogues/#{dialogue.slug}")

      assert has_element?(view, "#speaker-badge-0", "민수")
      assert has_element?(view, "#speaker-badge-1", "예슬")
      assert has_element?(view, "#speaker-badge-2", "민수")
    end

    test "speakers wear distinct persona colors, consistently across their lines", %{
      conn: conn,
      dialogue: dialogue
    } do
      {:ok, view, _html} = live(conn, ~p"/dialogues/#{dialogue.slug}")

      badge_class = fn index ->
        view
        |> element("#speaker-badge-#{index}")
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.attribute("class")
        |> hd()
      end

      # The color follows the speaker, not the line: the two speakers never
      # share one, and 민수's two lines wear the same one.
      refute badge_class.(0) == badge_class.(1)
      assert badge_class.(0) == badge_class.(2)
    end

    test "toggles translations on and off across the dialogue", %{conn: conn, dialogue: dialogue} do
      {:ok, view, _html} = live(conn, ~p"/dialogues/#{dialogue.slug}")

      # Initially translations are hidden
      refute has_element?(view, "#translation-0")
      refute has_element?(view, "#translation-1")

      # Click global toggle to show all translations
      view |> element("#toggle-translations") |> render_click()

      assert has_element?(view, "#translation-0", "Hello! Shall I offer you some fruit?")
      assert has_element?(view, "#translation-1", "Yes, please give me one kilo of apples.")
      assert has_element?(view, "#translation-2", "Here you are.")

      # Click global toggle again to hide all translations
      view |> element("#toggle-translations") |> render_click()

      refute has_element?(view, "#translation-0")
      refute has_element?(view, "#translation-1")
      refute has_element?(view, "#translation-2")
    end

    test "global toggle only reveals lines that have translations", %{conn: conn, deck: deck} do
      dialogue =
        dialogue_fixture(deck,
          slug: "partial-translations",
          title: "Partial Translations",
          speakers: @speakers,
          lines: [
            %{
              "speaker" => "minsu",
              "korean" => "첫 번째 문장입니다.",
              "translation" => "First sentence."
            },
            %{"speaker" => "yeseul", "korean" => "두 번째 문장에는 번역이 없습니다."},
            %{"speaker" => "minsu", "korean" => "세 번째 문장입니다.", "translation" => "Third sentence."}
          ]
        )

      {:ok, view, _html} = live(conn, ~p"/dialogues/#{dialogue.slug}")

      view |> element("#toggle-translations") |> render_click()

      assert has_element?(view, "#translation-0", "First sentence.")
      refute has_element?(view, "#translation-1")
      assert has_element?(view, "#translation-2", "Third sentence.")
    end

    test "renders cleanly without translation toggles when no translations are provided", %{
      conn: conn,
      deck: deck
    } do
      dialogue =
        dialogue_fixture(deck,
          slug: "korean-only",
          title: "Korean Only",
          speakers: @speakers,
          lines: [
            %{"speaker" => "minsu", "korean" => "한국어로만 된 대화입니다."},
            %{"speaker" => "yeseul", "korean" => "번역이 없습니다."}
          ]
        )

      {:ok, view, _html} = live(conn, ~p"/dialogues/#{dialogue.slug}")

      assert has_element?(view, "#dialogue-content")
      assert has_element?(view, "#dialogue-line-0", "한국어로만 된 대화입니다.")
      assert has_element?(view, "#dialogue-line-1", "번역이 없습니다.")

      refute has_element?(view, "#toggle-translations")
      refute has_element?(view, "#translation-0")
      refute has_element?(view, "#translation-1")
    end

    test "plays each line's pre-generated clip in its speaker's voice", %{
      conn: conn,
      dialogue: dialogue
    } do
      minsu_clip = clip_fixture("안녕하세요! 과일을 드릴까요?", voice: "voice-a")
      yeseul_clip = clip_fixture("네, 사과 한 킬로 주세요.", voice: "voice-b")

      {:ok, view, _html} = live(conn, ~p"/dialogues/#{dialogue.slug}")

      assert has_element?(
               view,
               "#line-0-speak[data-text='안녕하세요! 과일을 드릴까요?'][data-audio='#{Local.url(minsu_clip.storage_path)}']"
             )

      assert has_element?(
               view,
               "#line-1-speak[data-text='네, 사과 한 킬로 주세요.'][data-audio='#{Local.url(yeseul_clip.storage_path)}']"
             )
    end

    test "does not serve a clip recorded under another speaker's voice", %{
      conn: conn,
      dialogue: dialogue
    } do
      # Line 0 is 민수's, spoken with voice-a; a clip under voice-b is
      # another clip and doesn't answer for it.
      clip_fixture("안녕하세요! 과일을 드릴까요?", voice: "voice-b")

      {:ok, view, _html} = live(conn, ~p"/dialogues/#{dialogue.slug}")

      assert has_element?(view, "#line-0-speak[data-text='안녕하세요! 과일을 드릴까요?']")
      refute has_element?(view, "#line-0-speak[data-audio]")
    end

    test "offers no clip for a line that hasn't got one", %{conn: conn, dialogue: dialogue} do
      {:ok, view, _html} = live(conn, ~p"/dialogues/#{dialogue.slug}")

      refute has_element?(view, "#line-0-speak[data-audio]")
    end

    @tag :tmp_dir
    test "end-to-end: pack import, deck listing, navigation, and rendering", %{
      conn: conn,
      tmp_dir: dir
    } do
      pack = """
      deck:
        slug: daily-life
        title: Daily Life
        title_ko: 일상 생활
        kind: vocab
        position: 1
      defaults:
        kind: word
      items:
        - korean: 아침
          meaning: morning
      dialogues:
        - slug: my-morning
          title: My Morning
          title_ko: 나의 아침
          speakers:
            minsu:
              name: 민수
              voice: ko-KR-Wavenet-A
            yeseul:
              name: 예슬
              voice: ko-KR-Wavenet-B
          lines:
            - speaker: minsu
              korean: 안녕하세요! 아침이에요.
              translation: Hello! It's morning.
            - speaker: yeseul
              korean: 좋은 아침이에요.
      """

      path = Path.join(dir, "daily_life.yml")
      File.write!(path, pack)

      assert {:ok, stats} = Hanguko.Content.Importer.import_dir(dir)
      assert stats.dialogues.created == 1

      # 1. Deck detail page lists the dialogue
      {:ok, deck_view, _html} = live(conn, ~p"/decks/daily-life")
      assert has_element?(deck_view, "#dialogues")
      assert has_element?(deck_view, "#deck-ready-dialogues", "My Morning")
      assert has_element?(deck_view, "#read-dialogue-my-morning")

      # 2. Navigate from deck to the dialogue view
      deck_view
      |> element("#read-dialogue-my-morning")
      |> render_click()

      assert_redirect(deck_view, ~p"/dialogues/my-morning")

      # 3. Dialogue view displays title, lines with speaker badges, and back link
      {:ok, dialogue_view, _html} = live(conn, ~p"/dialogues/my-morning")
      assert has_element?(dialogue_view, "#dialogue-title", "My Morning")
      assert has_element?(dialogue_view, "#dialogue-title-ko", "나의 아침")
      assert has_element?(dialogue_view, "#dialogue-line-0", "안녕하세요! 아침이에요.")
      assert has_element?(dialogue_view, "#speaker-badge-0", "민수")
      assert has_element?(dialogue_view, "#speaker-badge-1", "예슬")
      assert has_element?(dialogue_view, "#back-to-deck[href='/decks/daily-life']")

      # 4. Navigate back to deck
      dialogue_view
      |> element("#back-to-deck")
      |> render_click()

      assert_redirect(dialogue_view, ~p"/decks/daily-life")
    end
  end

  describe "completion" do
    test "authenticated user marks and unmarks a dialogue", %{conn: conn, dialogue: dialogue} do
      %{conn: conn, scope: scope} = register_and_log_in_user(%{conn: conn})

      {:ok, view, _html} = live(conn, ~p"/dialogues/#{dialogue.slug}")

      assert has_element?(view, "#dialogue-complete-control")
      assert has_element?(view, "#mark-dialogue-complete", "Mark complete")
      refute has_element?(view, "#unmark-dialogue-complete")

      view |> element("#mark-dialogue-complete") |> render_click()

      assert has_element?(view, "#unmark-dialogue-complete", "Completed")
      assert Progress.dialogue_completed?(scope, dialogue)

      {:ok, reloaded_view, _html} = live(conn, ~p"/dialogues/#{dialogue.slug}")
      assert has_element?(reloaded_view, "#unmark-dialogue-complete", "Completed")

      reloaded_view |> element("#unmark-dialogue-complete") |> render_click()

      assert has_element?(reloaded_view, "#mark-dialogue-complete", "Mark complete")
      refute Progress.dialogue_completed?(scope, dialogue)

      {:ok, view_after_unmark, _html} = live(conn, ~p"/dialogues/#{dialogue.slug}")
      assert has_element?(view_after_unmark, "#mark-dialogue-complete", "Mark complete")
    end

    test "asks anonymous visitors to log in before marking a dialogue complete", %{
      conn: conn,
      dialogue: dialogue
    } do
      {:ok, view, _html} = live(conn, ~p"/dialogues/#{dialogue.slug}")

      assert has_element?(view, "#dialogue-complete-control")
      assert has_element?(view, "#mark-dialogue-complete", "Mark complete")

      assert {:error, {:live_redirect, %{to: "/users/log-in"}}} =
               view |> element("#mark-dialogue-complete") |> render_click()
    end

    test "an anonymous unmark asks for a log in too", %{conn: conn, dialogue: dialogue} do
      {:ok, view, _html} = live(conn, ~p"/dialogues/#{dialogue.slug}")

      assert {:error, {:live_redirect, %{to: "/users/log-in"}}} =
               render_click(view, "unmark_dialogue_complete", %{})
    end

    test "completed dialogue remains readable with working translations", %{
      conn: conn,
      dialogue: dialogue
    } do
      %{conn: conn} = register_and_log_in_user(%{conn: conn})
      {:ok, view, _html} = live(conn, ~p"/dialogues/#{dialogue.slug}")

      view |> element("#mark-dialogue-complete") |> render_click()
      assert has_element?(view, "#unmark-dialogue-complete")

      assert has_element?(view, "#dialogue-line-0", "안녕하세요! 과일을 드릴까요?")

      view |> element("#toggle-translations") |> render_click()

      assert has_element?(view, "#translation-0", "Hello! Shall I offer you some fruit?")

      view |> element("#toggle-translations") |> render_click()

      refute has_element?(view, "#translation-0")
    end
  end

  describe "locked dialogues" do
    setup %{deck: deck} do
      dialogue =
        dialogue_fixture(deck, slug: "market-day", title: "Market Day", title_ko: "장날")

      item = item_fixture(deck, korean: "사과", meaning: "apple")
      point = grammar_point_fixture(title: "-고 싶다")
      dialogue_item_dependency_fixture(dialogue, item)
      dialogue_grammar_dependency_fixture(dialogue, point)

      %{deck: deck, dialogue: dialogue, item: item, point: point}
    end

    test "shows what still needs learning instead of the dialogue", %{
      conn: conn,
      dialogue: dialogue,
      item: item,
      point: point
    } do
      {:ok, view, _html} = live(conn, ~p"/dialogues/#{dialogue.slug}")

      assert has_element?(view, "#dialogue-locked")
      assert has_element?(view, "#dialogue-title", "Market Day")
      assert has_element?(view, "#dialogue-dependency-item-#{item.id}", "사과")
      assert has_element?(view, "#dialogue-dependency-grammar-#{point.id}", "-고 싶다")
      refute has_element?(view, "#dialogue-content")
      refute has_element?(view, "#dialogue-complete-control")
      refute has_element?(view, "#toggle-translations")
    end

    test "stays locked until the grammar point is learned too, not just the vocabulary", %{
      conn: conn,
      dialogue: dialogue,
      item: item,
      point: point
    } do
      %{conn: conn, scope: scope} = register_and_log_in_user(%{conn: conn})
      card_fixture(scope.user, item, state: :review)

      {:ok, locked_view, _html} = live(conn, ~p"/dialogues/#{dialogue.slug}")
      assert has_element?(locked_view, "#dialogue-locked")
      refute has_element?(locked_view, "#dialogue-dependency-item-#{item.id}")
      assert has_element?(locked_view, "#dialogue-dependency-grammar-#{point.id}")

      Hanguko.Content.mark_grammar_learned(scope, point)

      {:ok, view, _html} = live(conn, ~p"/dialogues/#{dialogue.slug}")
      assert has_element?(view, "#dialogue-content")
      refute has_element?(view, "#dialogue-locked")
    end

    test "refuses to mark a locked dialogue complete", %{conn: conn, dialogue: dialogue} do
      %{conn: conn, scope: scope} = register_and_log_in_user(%{conn: conn})
      {:ok, view, _html} = live(conn, ~p"/dialogues/#{dialogue.slug}")

      render_click(view, "mark_dialogue_complete", %{})

      refute Progress.dialogue_completed?(scope, dialogue)
      assert has_element?(view, "#dialogue-locked")
    end

    test "stays readable after completion even if a dependency regresses", %{
      conn: conn,
      dialogue: dialogue,
      item: item,
      point: point
    } do
      %{conn: conn, scope: scope} = register_and_log_in_user(%{conn: conn})
      card = card_fixture(scope.user, item, state: :review)
      Hanguko.Content.mark_grammar_learned(scope, point)

      {:ok, view, _html} = live(conn, ~p"/dialogues/#{dialogue.slug}")
      view |> element("#mark-dialogue-complete") |> render_click()
      assert Progress.dialogue_completed?(scope, dialogue)

      # Both dependencies regress: the card goes back to learning and the
      # grammar point is un-marked.
      SRS.reset_card(scope, card.id)
      Hanguko.Content.unmark_grammar_learned(scope, point)

      {:ok, view_after, _html} = live(conn, ~p"/dialogues/#{dialogue.slug}")
      assert has_element?(view_after, "#dialogue-content")
      refute has_element?(view_after, "#dialogue-locked")
    end
  end
end
