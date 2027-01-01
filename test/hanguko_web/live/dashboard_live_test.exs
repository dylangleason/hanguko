defmodule HangukoWeb.DashboardLiveTest do
  use HangukoWeb.ConnCase, async: true

  import Hanguko.ContentFixtures
  import Hanguko.SRSFixtures

  alias Hanguko.Accounts.Scope
  alias Hanguko.SRS

  test "requires logging in", %{conn: conn} do
    assert {:error, {:redirect, %{to: "/users/log-in"}}} = live(conn, ~p"/dashboard")
  end

  describe "logged in" do
    setup :register_and_log_in_user

    test "suggests decks to users who aren't studying any", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/dashboard")

      assert has_element?(view, "#no-decks")
      assert has_element?(view, "#all-caught-up")
      refute has_element?(view, "#study-now")
    end

    test "shows today's work per deck", %{conn: conn, user: user} do
      scope = Scope.for_user(user)
      deck = deck_fixture(slug: "food", title: "Food")
      SRS.enroll_deck(scope, deck)
      apple = item_fixture(deck, position: 1)
      item_fixture(deck, position: 2)
      card_fixture(user, apple, due: DateTime.add(DateTime.utc_now(:second), -60))

      {:ok, view, _html} = live(conn, ~p"/dashboard")

      assert has_element?(view, "#today-due", "1")
      assert has_element?(view, "#today-new", "1")
      assert has_element?(view, "#study-now[href='/study']")
      assert has_element?(view, "#deck-#{deck.id}", "Food")
      assert has_element?(view, "#study-deck-#{deck.id}[href='/study?deck=food']")
      refute has_element?(view, "#limit-notice")
    end

    test "explains when today's new-card limit is used up", %{conn: conn, user: user} do
      scope = Scope.for_user(user)
      deck = deck_fixture()
      SRS.enroll_deck(scope, deck)
      learned = item_fixture(deck, position: 1)
      item_fixture(deck, position: 2)
      {:ok, _} = SRS.update_settings(scope, %{daily_new_limit: 1})
      now = DateTime.utc_now(:second)
      card_fixture(user, learned, introduced_at: now, due: DateTime.add(now, 3, :day))

      {:ok, view, _html} = live(conn, ~p"/dashboard")

      assert has_element?(view, "#today-new", "0")
      assert has_element?(view, "#limit-notice-new", "limit of 1 new card")
    end

    test "shows the readings that are ready to read", %{conn: conn, user: user} do
      deck = deck_fixture()
      apple = item_fixture(deck, korean: "사과", meaning: "apple")

      ready = reading_fixture(deck, slug: "ready-reading", title: "Ready Reading")
      reading_item_dependency_fixture(ready, apple)
      card_fixture(user, apple, state: :review)

      gated = reading_fixture(deck, slug: "gated-reading", title: "Gated Reading")
      reading_item_dependency_fixture(gated, item_fixture(deck, korean: "배"))

      completed = reading_fixture(deck, slug: "completed-reading", title: "Completed Reading")
      reading_completion_fixture(user, completed)

      {:ok, view, _html} = live(conn, ~p"/dashboard")

      assert has_element?(view, "#ready-to-read")
      assert has_element?(view, "#ready-reading-#{ready.id}", "Ready Reading")
      refute has_element?(view, "#ready-reading-#{gated.id}")
      refute has_element?(view, "#ready-reading-#{completed.id}")
    end

    test "shows the dialogues that are ready to read", %{conn: conn, user: user} do
      deck = deck_fixture()
      apple = item_fixture(deck, korean: "사과", meaning: "apple")

      ready = dialogue_fixture(deck, slug: "ready-dialogue", title: "Ready Dialogue")
      dialogue_item_dependency_fixture(ready, apple)
      card_fixture(user, apple, state: :review)

      gated = dialogue_fixture(deck, slug: "gated-dialogue", title: "Gated Dialogue")
      dialogue_item_dependency_fixture(gated, item_fixture(deck, korean: "배"))

      completed = dialogue_fixture(deck, slug: "completed-dialogue", title: "Completed Dialogue")
      dialogue_completion_fixture(user, completed)

      {:ok, view, _html} = live(conn, ~p"/dashboard")

      assert has_element?(view, "#ready-to-read")
      assert has_element?(view, "#ready-dialogue-#{ready.id}", "Ready Dialogue")
      refute has_element?(view, "#ready-dialogue-#{gated.id}")
      refute has_element?(view, "#ready-dialogue-#{completed.id}")
    end

    test "a dialogue joins Ready to Read as its last dependency is learned", %{
      conn: conn,
      user: user
    } do
      deck = deck_fixture()
      apple = item_fixture(deck, korean: "사과", meaning: "apple")
      dialogue = dialogue_fixture(deck, slug: "gated-dialogue", title: "Gated Dialogue")
      dialogue_item_dependency_fixture(dialogue, apple)

      {:ok, view, _html} = live(conn, ~p"/dashboard")
      refute has_element?(view, "#ready-dialogue-#{dialogue.id}")

      card_fixture(user, apple, state: :review)

      {:ok, view_after, _html} = live(conn, ~p"/dashboard")
      assert has_element?(view_after, "#ready-dialogue-#{dialogue.id}", "Gated Dialogue")
    end

    test "a reading joins Ready to Read as its last dependency is learned", %{
      conn: conn,
      user: user
    } do
      deck = deck_fixture()
      apple = item_fixture(deck, korean: "사과", meaning: "apple")
      reading = reading_fixture(deck, slug: "gated-reading", title: "Gated Reading")
      reading_item_dependency_fixture(reading, apple)

      {:ok, view, _html} = live(conn, ~p"/dashboard")
      refute has_element?(view, "#ready-reading-#{reading.id}")

      card_fixture(user, apple, state: :review)

      {:ok, view_after, _html} = live(conn, ~p"/dashboard")
      assert has_element?(view_after, "#ready-reading-#{reading.id}", "Gated Reading")
    end

    test "explains how readings unlock when none are ready", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/dashboard")

      assert has_element?(view, "#ready-to-read")
      assert has_element?(view, "#no-ready-readings")
    end

    test "remembers the browser's time zone", %{conn: conn, user: user} do
      conn = put_connect_params(conn, %{"timezone" => "Asia/Seoul"})
      {:ok, _view, _html} = live(conn, ~p"/dashboard")

      assert SRS.get_settings(Scope.for_user(user)).timezone == "Asia/Seoul"
    end
  end
end
