defmodule HangukoWeb.ReadingLiveTest do
  use HangukoWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Hanguko.AccountsFixtures
  import Hanguko.ContentFixtures

  alias Hanguko.Progress
  alias Hanguko.Repo
  alias Hanguko.SRS.{Card, ReviewLog}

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

    test "toggles translations on and off globally", %{conn: conn, reading: reading} do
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

    test "toggles individual paragraph translation independently and with global toggle", %{
      conn: conn,
      reading: reading
    } do
      {:ok, view, _html} = live(conn, ~p"/readings/#{reading.slug}")

      refute has_element?(view, "#translation-0")
      refute has_element?(view, "#translation-1")

      # Toggle only paragraph 0
      view |> element("#toggle-translation-0") |> render_click()

      assert has_element?(view, "#translation-0", "I wake up at seven in the morning.")
      refute has_element?(view, "#translation-1")

      # Reveal all
      view |> element("#toggle-translations") |> render_click()
      assert has_element?(view, "#translation-0")
      assert has_element?(view, "#translation-1")

      # Hide paragraph 0 while paragraph 1 remains visible
      view |> element("#toggle-translation-0") |> render_click()
      refute has_element?(view, "#translation-0")
      assert has_element?(view, "#translation-1")

      # Reveal paragraph 0 again
      view |> element("#toggle-translation-0") |> render_click()
      assert has_element?(view, "#translation-0")
      assert has_element?(view, "#translation-1")
    end

    test "handles readings where some paragraphs lack translations", %{
      conn: conn,
      deck: deck
    } do
      partial_reading =
        reading_fixture(deck,
          slug: "partial-translation",
          title: "Partial Translation",
          paragraphs: [
            %{"korean" => "첫 번째 문장입니다.", "translation" => "First sentence."},
            %{"korean" => "두 번째 문장입니다.", "translation" => nil}
          ]
        )

      {:ok, view, _html} = live(conn, ~p"/readings/#{partial_reading.slug}")

      assert has_element?(view, "#toggle-translations")
      assert has_element?(view, "#toggle-translation-0")
      refute has_element?(view, "#toggle-translation-1")

      # Toggle all reveals paragraph 0 and changes label to "Hide translations"
      view |> element("#toggle-translations") |> render_click()
      assert has_element?(view, "#translation-0", "First sentence.")
      assert has_element?(view, "#toggle-translations", "Hide translations")

      # Toggle all again hides paragraph 0
      view |> element("#toggle-translations") |> render_click()
      refute has_element?(view, "#translation-0")
      assert has_element?(view, "#toggle-translations", "Show translations")
    end
  end

  describe "completion" do
    test "anonymous visitor is redirected to login when clicking mark complete", %{
      conn: conn,
      reading: reading
    } do
      {:ok, view, _html} = live(conn, ~p"/readings/#{reading.slug}")

      view |> element("#mark-complete") |> render_click()

      assert_redirect(view, ~p"/users/log-in")
    end

    test "authenticated user marks complete without affecting SRS, and remains completed", %{
      conn: conn,
      reading: reading
    } do
      user = user_fixture()
      conn = log_in_user(conn, user)
      scope = %Hanguko.Accounts.Scope{user: user}

      cards_before = Repo.aggregate(Card, :count, :id)
      logs_before = Repo.aggregate(ReviewLog, :count, :id)

      {:ok, view, _html} = live(conn, ~p"/readings/#{reading.slug}")

      assert has_element?(view, "#mark-complete", "Mark complete")
      refute Progress.reading_completed?(scope, reading)

      # Click Mark complete
      view |> element("#mark-complete") |> render_click()

      assert has_element?(view, "#mark-complete", "Completed")
      assert Progress.reading_completed?(scope, reading)

      # Spaced repetition is untouched
      assert Repo.aggregate(Card, :count, :id) == cards_before
      assert Repo.aggregate(ReviewLog, :count, :id) == logs_before

      # Completed reading remains viewable and readable on demand on reload
      {:ok, view2, _html} = live(conn, ~p"/readings/#{reading.slug}")
      assert has_element?(view2, "#mark-complete", "Completed")
      assert has_element?(view2, "#paragraph-0", "저는 아침 일곱 시에 일어납니다.")

      # Clicking when already completed does not delete or change completion
      view2 |> element("#mark-complete") |> render_click()
      assert has_element?(view2, "#mark-complete", "Completed")
      assert Progress.reading_completed?(scope, reading)
    end

    test "completed reading remains viewable on demand after content is retired", %{
      conn: conn,
      deck: deck
    } do
      user = user_fixture()
      conn = log_in_user(conn, user)
      scope = %Hanguko.Accounts.Scope{user: user}

      retired_reading = reading_fixture(deck, slug: "retired-story", retired: true)

      # Other user or uncompleted user gets 404
      assert_raise Ecto.NoResultsError, fn ->
        live(conn, ~p"/readings/#{retired_reading.slug}")
      end

      # Mark complete for this user
      {:ok, _} = Progress.mark_reading_completed(scope, retired_reading)

      # Now this user can view the completed retired reading on demand
      {:ok, view, _html} = live(conn, ~p"/readings/#{retired_reading.slug}")
      assert has_element?(view, "#reading-content")
      assert has_element?(view, "#mark-complete", "Completed")
    end
  end
end
