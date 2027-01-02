defmodule HangukoWeb.ReadingLiveTest do
  use HangukoWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Hanguko.ContentFixtures
  import Hanguko.SRSFixtures

  alias Hanguko.{Progress, SRS}

  setup do
    deck = deck_fixture(title: "Food Deck", slug: "food-deck")

    reading =
      reading_fixture(deck,
        slug: "morning-routine",
        title: "Morning Routine",
        title_ko: "아침 일과",
        paragraphs: [
          %{
            "korean" => "저는 아침 일곱 시에 일어납니다.",
            "translation" => "I wake up at seven in the morning."
          },
          %{
            "korean" => "물을 한 잔 마시고 산책을 합니다.",
            "translation" => "I drink a glass of water and take a walk."
          }
        ]
      )

    %{deck: deck, reading: reading}
  end

  describe "show reading" do
    test "displays reading title, deck link, and formatted paragraphs", %{
      conn: conn,
      deck: deck,
      reading: reading
    } do
      {:ok, view, _html} = live(conn, ~p"/readings/#{reading.slug}")

      assert has_element?(view, "#reading-content")
      assert has_element?(view, "#reading-title", "Morning Routine")
      assert has_element?(view, "#reading-title-ko", "아침 일과")
      assert has_element?(view, "#paragraph-0", "저는 아침 일곱 시에 일어납니다.")
      assert has_element?(view, "#paragraph-1", "물을 한 잔 마시고 산책을 합니다.")
      assert has_element?(view, "#back-to-deck[href='/decks/#{deck.slug}']")
    end

    test "navigates back to the deck from reading view", %{
      conn: conn,
      deck: deck,
      reading: reading
    } do
      {:ok, view, _html} = live(conn, ~p"/readings/#{reading.slug}")

      view
      |> element("#back-to-deck")
      |> render_click()

      assert_redirect(view, ~p"/decks/#{deck.slug}")
    end

    test "toggles translations on and off", %{conn: conn, reading: reading} do
      {:ok, view, _html} = live(conn, ~p"/readings/#{reading.slug}")

      # Initially translations are hidden
      refute has_element?(view, "#translation-0")
      refute has_element?(view, "#translation-1")

      # Click global toggle to show all translations
      view |> element("#toggle-translations") |> render_click()

      assert has_element?(view, "#translation-0", "I wake up at seven in the morning.")
      assert has_element?(view, "#translation-1", "I drink a glass of water and take a walk.")

      # Click global toggle again to hide all translations
      view |> element("#toggle-translations") |> render_click()

      refute has_element?(view, "#translation-0")
      refute has_element?(view, "#translation-1")
    end

    @tag :tmp_dir
    test "end-to-end: pack import, deck listing, navigation, and text rendering", %{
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
      readings:
        - slug: my-morning
          title: My Morning
          title_ko: 나의 아침
          paragraphs:
            - korean: 저는 아침 일곱 시에 일어나요.
              translation: I wake up at 7 in the morning.
            - korean: 따뜻한 커피를 마셔요.
              translation: I drink warm coffee.
      """

      path = Path.join(dir, "daily_life.yml")
      File.write!(path, pack)

      assert {:ok, stats} = Hanguko.Content.Importer.import_dir(dir)
      assert stats.readings.created == 1

      # 1. Deck detail page lists available reading
      {:ok, deck_view, _html} = live(conn, ~p"/decks/daily-life")
      assert has_element?(deck_view, "#readings")
      assert has_element?(deck_view, "#deck-ready-readings", "My Morning")
      assert has_element?(deck_view, "#read-reading-my-morning")

      # 2. Navigate from deck to reading view
      deck_view
      |> element("#read-reading-my-morning")
      |> render_click()

      assert_redirect(deck_view, ~p"/readings/my-morning")

      # 3. Reading view displays title, paragraphs, and back link
      {:ok, reading_view, _html} = live(conn, ~p"/readings/my-morning")
      assert has_element?(reading_view, "#reading-title", "My Morning")
      assert has_element?(reading_view, "#reading-title-ko", "나의 아침")
      assert has_element?(reading_view, "#paragraph-0", "저는 아침 일곱 시에 일어나요.")
      assert has_element?(reading_view, "#paragraph-1", "따뜻한 커피를 마셔요.")
      assert has_element?(reading_view, "#back-to-deck[href='/decks/daily-life']")

      # 4. Navigate back to deck
      reading_view
      |> element("#back-to-deck")
      |> render_click()

      assert_redirect(reading_view, ~p"/decks/daily-life")
    end

    test "renders cleanly without translation toggles when no translations are provided", %{
      conn: conn,
      deck: deck
    } do
      reading =
        reading_fixture(deck,
          slug: "korean-only",
          title: "Korean Only",
          paragraphs: [
            %{"korean" => "한국어로만 작성된 글입니다."},
            %{"korean" => "번역이 없습니다."}
          ]
        )

      {:ok, view, _html} = live(conn, ~p"/readings/#{reading.slug}")

      assert has_element?(view, "#reading-content")
      assert has_element?(view, "#paragraph-0", "한국어로만 작성된 글입니다.")
      assert has_element?(view, "#paragraph-1", "번역이 없습니다.")

      refute has_element?(view, "#toggle-translations")
      refute has_element?(view, "#toggle-translation-0")
      refute has_element?(view, "#toggle-translation-1")
      refute has_element?(view, "#translation-0")
      refute has_element?(view, "#translation-1")
    end

    test "toggles individual paragraph translations", %{conn: conn, reading: reading} do
      {:ok, view, _html} = live(conn, ~p"/readings/#{reading.slug}")

      refute has_element?(view, "#translation-0")
      refute has_element?(view, "#translation-1")

      view |> element("#toggle-translation-0") |> render_click()

      assert has_element?(view, "#translation-0", "I wake up at seven in the morning.")
      refute has_element?(view, "#translation-1")

      view |> element("#toggle-translation-0") |> render_click()

      refute has_element?(view, "#translation-0")
      refute has_element?(view, "#translation-1")
    end

    test "global toggle interacts with per-paragraph toggles", %{conn: conn, reading: reading} do
      {:ok, view, _html} = live(conn, ~p"/readings/#{reading.slug}")

      # Reveal a single paragraph on its own
      view |> element("#toggle-translation-0") |> render_click()

      assert has_element?(view, "#translation-0")
      refute has_element?(view, "#translation-1")

      # The global toggle reveals the rest, since not all were visible yet
      view |> element("#toggle-translations") |> render_click()

      assert has_element?(view, "#translation-0")
      assert has_element?(view, "#translation-1")

      # With everything visible, the global toggle hides all of it
      view |> element("#toggle-translations") |> render_click()

      refute has_element?(view, "#translation-0")
      refute has_element?(view, "#translation-1")

      # Per-paragraph controls still work after a global toggle
      view |> element("#toggle-translation-1") |> render_click()

      assert has_element?(view, "#translation-1")
      refute has_element?(view, "#translation-0")
    end

    test "global toggle only reveals paragraphs that have translations", %{
      conn: conn,
      deck: deck
    } do
      reading =
        reading_fixture(deck,
          slug: "partial-translations",
          title: "Partial Translations",
          paragraphs: [
            %{"korean" => "첫 번째 문장입니다.", "translation" => "First sentence."},
            %{"korean" => "두 번째 문장에는 번역이 없습니다."},
            %{"korean" => "세 번째 문장입니다.", "translation" => "Third sentence."}
          ]
        )

      {:ok, view, _html} = live(conn, ~p"/readings/#{reading.slug}")

      # The paragraph without a translation gets no control at all
      refute has_element?(view, "#toggle-translation-1")
      assert has_element?(view, "#toggle-translation-0")
      assert has_element?(view, "#toggle-translation-2")

      view |> element("#toggle-translations") |> render_click()

      assert has_element?(view, "#translation-0", "First sentence.")
      refute has_element?(view, "#translation-1")
      assert has_element?(view, "#translation-2", "Third sentence.")
    end

    test "blank translations are not treated as translatable", %{conn: conn, deck: deck} do
      reading =
        reading_fixture(deck,
          slug: "blank-translation",
          title: "Blank Translation",
          paragraphs: [
            %{"korean" => "번역이 빈 문장입니다.", "translation" => ""},
            %{"korean" => "두 번째 문장입니다.", "translation" => "Second sentence."}
          ]
        )

      {:ok, view, _html} = live(conn, ~p"/readings/#{reading.slug}")

      refute has_element?(view, "#toggle-translation-0")
      assert has_element?(view, "#toggle-translation-1")

      view |> element("#toggle-translations") |> render_click()

      refute has_element?(view, "#translation-0")
      assert has_element?(view, "#translation-1", "Second sentence.")
    end
  end

  describe "completion" do
    test "authenticated user marks and unmarks a reading", %{conn: conn, reading: reading} do
      %{conn: conn, scope: scope} = register_and_log_in_user(%{conn: conn})

      {:ok, view, _html} = live(conn, ~p"/readings/#{reading.slug}")

      assert has_element?(view, "#reading-complete-control")
      assert has_element?(view, "#mark-reading-complete", "Mark complete")
      refute has_element?(view, "#unmark-reading-complete")

      view |> element("#mark-reading-complete") |> render_click()

      assert has_element?(view, "#unmark-reading-complete", "Completed")
      assert Progress.reading_completed?(scope, reading)

      {:ok, reloaded_view, _html} = live(conn, ~p"/readings/#{reading.slug}")
      assert has_element?(reloaded_view, "#unmark-reading-complete", "Completed")

      reloaded_view |> element("#unmark-reading-complete") |> render_click()

      assert has_element?(reloaded_view, "#mark-reading-complete", "Mark complete")
      refute Progress.reading_completed?(scope, reading)

      {:ok, view_after_unmark, _html} = live(conn, ~p"/readings/#{reading.slug}")
      assert has_element?(view_after_unmark, "#mark-reading-complete", "Mark complete")
    end

    test "asks anonymous visitors to log in before marking a reading complete", %{
      conn: conn,
      reading: reading
    } do
      {:ok, view, _html} = live(conn, ~p"/readings/#{reading.slug}")

      assert has_element?(view, "#reading-complete-control")
      assert has_element?(view, "#mark-reading-complete", "Mark complete")

      assert {:error, {:live_redirect, %{to: "/users/log-in"}}} =
               view |> element("#mark-reading-complete") |> render_click()
    end

    test "an anonymous unmark asks for a log in too", %{conn: conn, reading: reading} do
      {:ok, view, _html} = live(conn, ~p"/readings/#{reading.slug}")

      assert {:error, {:live_redirect, %{to: "/users/log-in"}}} =
               render_click(view, "unmark_reading_complete", %{})
    end

    test "completed reading remains readable with working translations", %{
      conn: conn,
      reading: reading
    } do
      %{conn: conn} = register_and_log_in_user(%{conn: conn})
      {:ok, view, _html} = live(conn, ~p"/readings/#{reading.slug}")

      view |> element("#mark-reading-complete") |> render_click()
      assert has_element?(view, "#unmark-reading-complete")

      assert has_element?(view, "#paragraph-0", "저는 아침 일곱 시에 일어납니다.")
      assert has_element?(view, "#paragraph-1", "물을 한 잔 마시고 산책을 합니다.")

      view |> element("#toggle-translations") |> render_click()

      assert has_element?(view, "#translation-0", "I wake up at seven in the morning.")
      assert has_element?(view, "#translation-1", "I drink a glass of water and take a walk.")

      view |> element("#toggle-translations") |> render_click()

      refute has_element?(view, "#translation-0")
      refute has_element?(view, "#translation-1")
    end
  end

  describe "locked readings" do
    setup %{deck: deck} do
      reading =
        reading_fixture(deck, slug: "market-day", title: "Market Day", title_ko: "장날")

      item = item_fixture(deck, korean: "사과", meaning: "apple")
      point = grammar_point_fixture(title: "-고 싶다")
      reading_item_dependency_fixture(reading, item)
      reading_grammar_dependency_fixture(reading, point)

      %{deck: deck, reading: reading, item: item, point: point}
    end

    test "shows what still needs learning instead of the reading", %{
      conn: conn,
      reading: reading,
      item: item,
      point: point
    } do
      {:ok, view, _html} = live(conn, ~p"/readings/#{reading.slug}")

      assert has_element?(view, "#reading-locked")
      assert has_element?(view, "#reading-title", "Market Day")
      assert has_element?(view, "#reading-dependency-item-#{item.id}", "사과")
      assert has_element?(view, "#reading-dependency-grammar-#{point.id}", "-고 싶다")
      refute has_element?(view, "#reading-content")
      refute has_element?(view, "#reading-complete-control")
      refute has_element?(view, "#toggle-translations")
    end

    test "stays locked until the grammar point is learned too, not just the vocabulary", %{
      conn: conn,
      reading: reading,
      item: item,
      point: point
    } do
      %{conn: conn, scope: scope} = register_and_log_in_user(%{conn: conn})
      card_fixture(scope.user, item, state: :review)

      {:ok, locked_view, _html} = live(conn, ~p"/readings/#{reading.slug}")
      assert has_element?(locked_view, "#reading-locked")
      refute has_element?(locked_view, "#reading-dependency-item-#{item.id}")
      assert has_element?(locked_view, "#reading-dependency-grammar-#{point.id}")

      Hanguko.Content.mark_grammar_learned(scope, point)

      {:ok, view, _html} = live(conn, ~p"/readings/#{reading.slug}")
      assert has_element?(view, "#reading-content")
      refute has_element?(view, "#reading-locked")
    end

    test "refuses to mark a locked reading complete", %{conn: conn, reading: reading} do
      %{conn: conn, scope: scope} = register_and_log_in_user(%{conn: conn})
      {:ok, view, _html} = live(conn, ~p"/readings/#{reading.slug}")

      render_click(view, "mark_reading_complete", %{})

      refute Progress.reading_completed?(scope, reading)
      assert has_element?(view, "#reading-locked")
    end

    test "stays readable after completion even if a dependency regresses", %{
      conn: conn,
      reading: reading,
      item: item,
      point: point
    } do
      %{conn: conn, scope: scope} = register_and_log_in_user(%{conn: conn})
      card = card_fixture(scope.user, item, state: :review)
      Hanguko.Content.mark_grammar_learned(scope, point)

      {:ok, view, _html} = live(conn, ~p"/readings/#{reading.slug}")
      view |> element("#mark-reading-complete") |> render_click()
      assert Progress.reading_completed?(scope, reading)

      # Both dependencies regress: the card goes back to learning and the
      # grammar point is un-marked.
      SRS.reset_card(scope, card.id)
      Hanguko.Content.unmark_grammar_learned(scope, point)

      {:ok, view_after, _html} = live(conn, ~p"/readings/#{reading.slug}")
      assert has_element?(view_after, "#reading-content")
      refute has_element?(view_after, "#reading-locked")
    end
  end
end
