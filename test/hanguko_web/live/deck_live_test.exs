defmodule HangukoWeb.DeckLiveTest do
  use HangukoWeb.ConnCase, async: true

  import Hanguko.AudioFixtures
  import Hanguko.ContentFixtures
  import Hanguko.SRSFixtures

  alias Hanguko.Audio.Storage.Local
  alias Hanguko.{Content, Progress, SRS}

  @now ~U[2026-09-15 03:00:00Z]

  setup do
    food = deck_fixture(kind: :vocab, slug: "food", title: "Food", title_ko: "음식")
    phrases = deck_fixture(kind: :phrases, slug: "essentials", title: "Survival phrases")

    apple = item_fixture(food, korean: "사과", meaning: "apple", romanization: "sagwa")

    hello =
      item_fixture(phrases,
        korean: "안녕하세요",
        kind: :phrase,
        meaning: "hello; hi",
        metadata: %{"politeness" => "polite", "literal" => "Are you at peace?"}
      )

    %{food: food, phrases: phrases, apple: apple, hello: hello}
  end

  describe "Index" do
    test "lists decks and filters by kind", %{conn: conn, food: food, phrases: phrases} do
      {:ok, view, _html} = live(conn, ~p"/decks")
      assert has_element?(view, "#decks-#{food.id}", "Food")
      assert has_element?(view, "#decks-#{phrases.id}", "Survival phrases")

      view |> element("#filter-phrases") |> render_click()
      assert_patch(view, ~p"/decks?kind=phrases")
      refute has_element?(view, "#decks-#{food.id}")
      assert has_element?(view, "#decks-#{phrases.id}")
    end

    test "leaves grammar sentence decks to the grammar lessons", %{conn: conn} do
      sentences = deck_fixture(kind: :sentences, title: "Sentence basics")

      {:ok, view, _html} = live(conn, ~p"/decks")
      refute has_element?(view, "#decks-#{sentences.id}")

      # Not even by asking for them directly.
      {:ok, view, _html} = live(conn, ~p"/decks?kind=sentences")
      refute has_element?(view, "#decks-#{sentences.id}")
    end

    test "asks anonymous visitors to log in to study", %{conn: conn, food: food} do
      {:ok, view, _html} = live(conn, ~p"/decks")
      assert has_element?(view, "a#enroll-#{food.id}[href='/users/log-in']")
    end

    test "enrolls and unenrolls the current user", %{conn: conn, food: food} do
      %{conn: conn, scope: scope} = register_and_log_in_user(%{conn: conn}) |> with_scope()
      {:ok, view, _html} = live(conn, ~p"/decks")

      view |> element("#enroll-#{food.id}") |> render_click()
      assert has_element?(view, "#enroll-#{food.id}[aria-pressed='true']")
      assert SRS.enrolled?(scope, food)

      view |> element("#enroll-#{food.id}") |> render_click()
      assert has_element?(view, "#enroll-#{food.id}[aria-pressed='false']")
      refute SRS.enrolled?(scope, food)
    end
  end

  describe "Show" do
    test "lists the deck's items", %{conn: conn, phrases: phrases, hello: hello} do
      {:ok, view, _html} = live(conn, ~p"/decks/#{phrases.slug}")

      assert has_element?(view, "#items-#{hello.id}", "안녕하세요")
      assert has_element?(view, "#items-#{hello.id}", "hello, hi")
      assert has_element?(view, "#items-#{hello.id}", "Are you at peace?")
      assert has_element?(view, "#items-#{hello.id}", "해요체")
      assert has_element?(view, "#items-#{hello.id}-speak[data-text='안녕하세요']")
      assert has_element?(view, "#toggle-meaning")
    end

    test "plays the clip an item already has", %{conn: conn, phrases: phrases, hello: hello} do
      clip = clip_fixture("안녕하세요")

      {:ok, view, _html} = live(conn, ~p"/decks/#{phrases.slug}")

      assert has_element?(
               view,
               "#items-#{hello.id}-speak[data-audio='#{Local.url(clip.storage_path)}']"
             )
    end

    test "offers no clip for an item that hasn't got one", %{
      conn: conn,
      phrases: phrases,
      hello: hello
    } do
      {:ok, view, _html} = live(conn, ~p"/decks/#{phrases.slug}")

      refute has_element?(view, "#items-#{hello.id}-speak[data-audio]")
    end

    test "enrolls the current user", %{conn: conn, food: food} do
      %{conn: conn, scope: scope} = register_and_log_in_user(%{conn: conn}) |> with_scope()
      {:ok, view, _html} = live(conn, ~p"/decks/#{food.slug}")

      view |> element("#enroll") |> render_click()
      assert has_element?(view, "#enroll[aria-pressed='true']")
      assert SRS.enrolled?(scope, food)
    end

    test "lists available readings with links to study them", %{conn: conn, food: food} do
      reading =
        reading_fixture(food, slug: "food-culture", title: "Eating in Korea", title_ko: "한국의 음식")

      {:ok, view, _html} = live(conn, ~p"/decks/#{food.slug}")

      assert has_element?(view, "#readings")
      assert has_element?(view, "#reading-#{reading.id}", "Eating in Korea")
      assert has_element?(view, "#reading-#{reading.id}", "한국의 음식")
      assert has_element?(view, "#reading-#{reading.id} a[href='/readings/#{reading.slug}']")

      view
      |> element("#read-reading-#{reading.slug}")
      |> render_click()

      assert_redirect(view, ~p"/readings/#{reading.slug}")
    end

    test "lists available dialogues with links to open them", %{conn: conn, food: food} do
      dialogue =
        dialogue_fixture(food, slug: "market-chat", title: "Market Chat", title_ko: "시장 대화")

      {:ok, view, _html} = live(conn, ~p"/decks/#{food.slug}")

      assert has_element?(view, "#dialogues")
      assert has_element?(view, "#dialogue-#{dialogue.id}", "Market Chat")
      assert has_element?(view, "#dialogue-#{dialogue.id}", "시장 대화")
      assert has_element?(view, "#dialogue-#{dialogue.id} a[href='/dialogues/#{dialogue.slug}']")

      view
      |> element("#read-dialogue-#{dialogue.slug}")
      |> render_click()

      assert_redirect(view, ~p"/dialogues/#{dialogue.slug}")
    end

    test "groups dialogues into ready, completed, and locked sections", %{
      conn: conn,
      food: food,
      apple: apple
    } do
      %{conn: conn, scope: scope} = register_and_log_in_user(%{conn: conn})

      ready = dialogue_fixture(food, slug: "ready-dialogue", title: "Ready Dialogue")

      locked = dialogue_fixture(food, slug: "locked-dialogue", title: "Locked Dialogue")
      dialogue_item_dependency_fixture(locked, apple)

      completed = dialogue_fixture(food, slug: "done-dialogue", title: "Done Dialogue")
      dialogue_completion_fixture(scope.user, completed, completed_at: @now)

      {:ok, view, _html} = live(conn, ~p"/decks/#{food.slug}")

      assert has_element?(view, "#dialogues-ready", "Ready Dialogue")
      assert has_element?(view, "#dialogues-completed", "Done Dialogue")
      assert has_element?(view, "#dialogues-locked", "Locked Dialogue")

      # The ready and completed dialogues can be opened; the locked one can't.
      assert has_element?(view, "#read-dialogue-#{ready.slug}")
      assert has_element?(view, "#read-dialogue-#{completed.slug}")
      refute has_element?(view, "#read-dialogue-#{locked.slug}")

      # The locked dialogue summarizes what still needs learning.
      assert has_element?(view, "#dialogue-dependencies-#{locked.id}", "사과")
    end

    test "a locked dialogue becomes ready once its dependencies are learned", %{
      conn: conn,
      food: food,
      apple: apple
    } do
      %{conn: conn, scope: scope} = register_and_log_in_user(%{conn: conn})

      dialogue = dialogue_fixture(food, slug: "gated-dialogue", title: "Gated Dialogue")
      dialogue_item_dependency_fixture(dialogue, apple)

      {:ok, view, _html} = live(conn, ~p"/decks/#{food.slug}")
      assert has_element?(view, "#dialogues-locked", "Gated Dialogue")

      card_fixture(scope.user, apple, state: :review)

      {:ok, view_after, _html} = live(conn, ~p"/decks/#{food.slug}")
      assert has_element?(view_after, "#dialogues-ready", "Gated Dialogue")
      refute has_element?(view_after, "#dialogues-locked", "Gated Dialogue")
    end

    test "shows a completion badge only for completed dialogues", %{conn: conn, food: food} do
      completed = dialogue_fixture(food, slug: "completed-dialogue", title: "Completed Dialogue")

      uncompleted =
        dialogue_fixture(food, slug: "uncompleted-dialogue", title: "Uncompleted Dialogue")

      %{conn: conn, scope: scope} = register_and_log_in_user(%{conn: conn})

      dialogue_completion_fixture(scope.user, completed, completed_at: @now)

      {:ok, view, _html} = live(conn, ~p"/decks/#{food.slug}")

      assert has_element?(view, "#dialogue-complete-badge-#{completed.id}")
      refute has_element?(view, "#dialogue-complete-badge-#{uncompleted.id}")
    end

    test "shows no dialogue completion badges to anonymous visitors", %{conn: conn, food: food} do
      dialogue = dialogue_fixture(food, slug: "completed-dialogue", title: "Completed Dialogue")
      %{scope: scope} = register_and_log_in_user(%{conn: conn})
      dialogue_completion_fixture(scope.user, dialogue, completed_at: @now)

      {:ok, view, _html} = live(conn, ~p"/decks/#{food.slug}")

      refute has_element?(view, "#dialogue-complete-badge-#{dialogue.id}")
    end

    test "shows a completion badge only for completed readings", %{conn: conn, food: food} do
      completed = reading_fixture(food, slug: "completed-reading", title: "Completed Reading")

      uncompleted =
        reading_fixture(food, slug: "uncompleted-reading", title: "Uncompleted Reading")

      %{conn: conn, scope: scope} = register_and_log_in_user(%{conn: conn})

      reading_completion_fixture(scope.user, completed, completed_at: @now)

      {:ok, view, _html} = live(conn, ~p"/decks/#{food.slug}")

      assert has_element?(view, "#reading-complete-badge-#{completed.id}")
      refute has_element?(view, "#reading-complete-badge-#{uncompleted.id}")
    end

    test "shows no completion badges to anonymous visitors", %{conn: conn, food: food} do
      reading = reading_fixture(food, slug: "completed-reading", title: "Completed Reading")
      %{scope: scope} = register_and_log_in_user(%{conn: conn})
      reading_completion_fixture(scope.user, reading, completed_at: @now)

      {:ok, view, _html} = live(conn, ~p"/decks/#{food.slug}")

      refute has_element?(view, "#reading-complete-badge-#{reading.id}")
    end

    test "shows a completion badge after the reading is marked complete", %{
      conn: conn,
      food: food
    } do
      reading = reading_fixture(food, slug: "food-culture", title: "Eating in Korea")
      %{conn: conn, scope: scope} = register_and_log_in_user(%{conn: conn})

      {:ok, deck_view, _html} = live(conn, ~p"/decks/#{food.slug}")
      refute has_element?(deck_view, "#reading-complete-badge-#{reading.id}")

      {:ok, reading_view, _html} = live(conn, ~p"/readings/#{reading.slug}")
      reading_view |> element("#mark-reading-complete") |> render_click()
      assert Progress.reading_completed?(scope, reading)

      {:ok, deck_view_after, _html} = live(conn, ~p"/decks/#{food.slug}")
      assert has_element?(deck_view_after, "#reading-complete-badge-#{reading.id}")
    end

    test "groups readings into ready, completed, and locked sections", %{
      conn: conn,
      food: food,
      apple: apple
    } do
      %{conn: conn, scope: scope} = register_and_log_in_user(%{conn: conn})

      ready = reading_fixture(food, slug: "ready-reading", title: "Ready Reading")

      locked = reading_fixture(food, slug: "locked-reading", title: "Locked Reading")
      reading_item_dependency_fixture(locked, apple)

      completed = reading_fixture(food, slug: "done-reading", title: "Done Reading")
      reading_completion_fixture(scope.user, completed, completed_at: @now)

      {:ok, view, _html} = live(conn, ~p"/decks/#{food.slug}")

      assert has_element?(view, "#readings-ready", "Ready Reading")
      assert has_element?(view, "#readings-completed", "Done Reading")
      assert has_element?(view, "#readings-locked", "Locked Reading")

      # The ready and completed readings can be opened; the locked one can't.
      assert has_element?(view, "#read-reading-#{ready.slug}")
      assert has_element?(view, "#read-reading-#{completed.slug}")
      refute has_element?(view, "#read-reading-#{locked.slug}")

      # The locked reading summarizes what still needs learning.
      assert has_element?(view, "#reading-dependencies-#{locked.id}", "사과")
    end

    test "a locked reading becomes ready once its dependencies are learned", %{
      conn: conn,
      food: food,
      apple: apple
    } do
      %{conn: conn, scope: scope} = register_and_log_in_user(%{conn: conn})

      reading = reading_fixture(food, slug: "gated-reading", title: "Gated Reading")
      reading_item_dependency_fixture(reading, apple)

      {:ok, view, _html} = live(conn, ~p"/decks/#{food.slug}")
      assert has_element?(view, "#readings-locked", "Gated Reading")

      card_fixture(scope.user, apple, state: :review)

      {:ok, view_after, _html} = live(conn, ~p"/decks/#{food.slug}")
      assert has_element?(view_after, "#readings-ready", "Gated Reading")
      refute has_element?(view_after, "#readings-locked", "Gated Reading")
    end

    test "a locked reading becomes ready once its grammar point is learned", %{
      conn: conn,
      food: food
    } do
      %{conn: conn, scope: scope} = register_and_log_in_user(%{conn: conn})

      point = grammar_point_fixture()
      reading = reading_fixture(food, slug: "gated-grammar", title: "Gated Grammar Reading")
      reading_grammar_dependency_fixture(reading, point)

      {:ok, view, _html} = live(conn, ~p"/decks/#{food.slug}")
      assert has_element?(view, "#readings-locked", "Gated Grammar Reading")

      Content.mark_grammar_learned(scope, point)

      {:ok, view_after, _html} = live(conn, ~p"/decks/#{food.slug}")
      assert has_element?(view_after, "#readings-ready", "Gated Grammar Reading")
      refute has_element?(view_after, "#readings-locked", "Gated Grammar Reading")
    end

    test "shows locked readings to anonymous visitors as locked", %{conn: conn, food: food} do
      reading = reading_fixture(food, slug: "gated-reading", title: "Gated Reading")
      reading_item_dependency_fixture(reading, item_fixture(food, korean: "배"))

      {:ok, view, _html} = live(conn, ~p"/decks/#{food.slug}")

      assert has_element?(view, "#readings-locked", "Gated Reading")
      refute has_element?(view, "#readings-ready", "Gated Reading")
    end

    test "returns 404 for unknown decks", %{conn: conn} do
      assert_raise Ecto.NoResultsError, fn -> live(conn, ~p"/decks/nope") end
    end
  end

  defp with_scope(%{user: user} = context),
    do: Map.put(context, :scope, Hanguko.Accounts.Scope.for_user(user))
end
