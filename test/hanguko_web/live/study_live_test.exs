defmodule HangukoWeb.StudyLiveTest do
  use HangukoWeb.ConnCase, async: true

  import Hanguko.AudioFixtures
  import Hanguko.ContentFixtures
  import Hanguko.SRSFixtures

  alias Hanguko.Accounts.Scope
  alias Hanguko.Audio.Storage.Local
  alias Hanguko.Repo
  alias Hanguko.SRS
  alias Hanguko.SRS.Card

  test "requires logging in", %{conn: conn} do
    assert {:error, {:redirect, %{to: "/users/log-in"}}} = live(conn, ~p"/study")
  end

  describe "logged in" do
    setup :register_and_log_in_user

    setup %{user: user} do
      scope = Scope.for_user(user)
      deck = deck_fixture(title: "Food")
      SRS.enroll_deck(scope, deck)

      apple =
        item_fixture(deck, position: 1, korean: "사과", meaning: "apple", romanization: "sagwa")

      water = item_fixture(deck, position: 2, korean: "물", meaning: "water", romanization: "mul")

      %{scope: scope, deck: deck, apple: apple, water: water}
    end

    setup context do
      if context[:typed_answers], do: typed_recall_cards(context), else: :ok
    end

    test "plays the stored clip for the card on screen", %{conn: conn} do
      clip = clip_fixture("사과")

      {:ok, view, _html} = live(conn, ~p"/study?deck=food")

      assert has_element?(view, "#study-speak[data-audio='#{Local.url(clip.storage_path)}']")
    end

    test "offers synthesis for a card with no clip", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/study?deck=food")

      assert has_element?(view, "#study-speak[data-remote='true']")
      refute has_element?(view, "#study-speak[data-audio]")
    end

    test "fetches the next card's clip while this one is on screen", %{conn: conn} do
      clip_fixture("사과")
      water = clip_fixture("물")

      {:ok, view, _html} = live(conn, ~p"/study?deck=food")

      assert has_element?(view, "#next-audio[src='#{Local.url(water.storage_path)}']")
    end

    test "fetches nothing when the next card has no clip", %{conn: conn} do
      clip_fixture("사과")

      {:ok, view, _html} = live(conn, ~p"/study?deck=food")

      refute has_element?(view, "#next-audio")
    end

    test "skips clip lookup during dead render", %{conn: conn} do
      clip_fixture("사과")
      handler_id = record_clip_queries()

      conn = get(conn, ~p"/study?deck=food")
      assert html_response(conn, 200) =~ "사과"
      refute_received {:clip_queried, _}

      :telemetry.detach(handler_id)
    end

    test "resolves clip URLs once per card across the session", %{conn: conn, deck: deck} do
      clip_fixture("사과")
      clip_fixture("물")
      _bread = item_fixture(deck, position: 3, korean: "빵", meaning: "bread")
      clip_fixture("빵")

      handler_id = record_clip_queries()

      {:ok, view, _html} = live(conn, ~p"/study?deck=food")

      # Initial mount resolves clips for current card ("사과") and upcoming ("물")
      assert_received {:clip_queried, _}
      flush_clip_queries()

      # Moving to "물" only resolves the new upcoming card ("빵"); "물" is not queried again
      render_hook(view, "flip", %{})
      rate(view, 3)

      bread_key = Hanguko.Audio.clip_key("빵")
      water_key = Hanguko.Audio.clip_key("물")

      assert_receive {:clip_queried, params}
      assert bread_key in params
      refute water_key in params
      refute_received {:clip_queried, _}

      # Moving to "빵" has no upcoming card, and "빵" is already cached; no query occurs
      render_hook(view, "flip", %{})
      rate(view, 3)

      refute_received {:clip_queried, _}

      # Undoing brings back "물" which is already cached; no query occurs
      view |> element("#undo") |> render_click()

      refute_received {:clip_queried, _}
      :telemetry.detach(handler_id)
    end

    test "does not re-query cards that have no stored clip", %{conn: conn, deck: deck} do
      clip_fixture("사과")
      _grape = item_fixture(deck, position: 3, korean: "포도", meaning: "grape")

      handler_id = record_clip_queries()

      {:ok, view, _html} = live(conn, ~p"/study?deck=food")
      flush_clip_queries()

      # Move from "사과" to "물" (upcoming is "포도", which has no clip)
      render_hook(view, "flip", %{})
      rate(view, 3)

      grape_key = Hanguko.Audio.clip_key("포도")
      assert_receive {:clip_queried, params}
      assert grape_key in params

      # Move from "물" to "포도" - "포도" is now current, but was already checked and recorded
      render_hook(view, "flip", %{})
      rate(view, 3)

      refute_received {:clip_queried, _}
      :telemetry.detach(handler_id)
    end

    defp record_clip_queries(test_pid \\ self()) do
      handler_id = "test-study-clip-#{System.unique_integer([:positive])}"

      :telemetry.attach(
        handler_id,
        [:hanguko, :repo, :query],
        fn _event, _measurements, metadata, _config ->
          if String.contains?(metadata.query, "audio_clips") do
            send(test_pid, {:clip_queried, List.flatten(metadata[:params] || [])})
          end
        end,
        nil
      )

      on_exit(fn -> :telemetry.detach(handler_id) end)
      handler_id
    end

    defp flush_clip_queries do
      receive do
        {:clip_queried, _} -> flush_clip_queries()
      after
        0 -> :ok
      end
    end

    defp rate(view, rating) do
      key = view |> element("#study") |> render() |> data_key()
      render_hook(view, "rate", %{"rating" => to_string(rating), "key" => key})
    end

    defp data_key(html) do
      [key] = html |> LazyHTML.from_fragment() |> LazyHTML.attribute("data-key")
      key
    end

    test "shows a card, reveals the answer and moves on after rating", %{
      conn: conn,
      user: user,
      apple: apple
    } do
      {:ok, view, _html} = live(conn, ~p"/study")

      assert has_element?(view, "#card-front", "사과")
      assert has_element?(view, "#card-deck", "Food")
      assert has_element?(view, "#count-new", "2")
      refute has_element?(view, "#card-answer")
      refute has_element?(view, "#rating-buttons")

      view |> element("#show-answer") |> render_click()
      assert has_element?(view, "#card-answer", "apple")
      assert has_element?(view, "#card-answer", "sagwa")
      # New card intervals: Again 1m, Good 10m
      assert has_element?(view, "#rate-1", "1m")
      assert has_element?(view, "#rate-3", "10m")

      view |> element("#rate-3") |> render_click()

      assert has_element?(view, "#card-front", "물")
      assert has_element?(view, "#undo")

      assert %Card{state: :learning, template: :recognition} =
               Repo.get_by!(Card, user_id: user.id, item_id: apple.id)
    end

    test "ignores ratings before the answer is shown or for another card", %{
      conn: conn,
      user: user
    } do
      {:ok, view, _html} = live(conn, ~p"/study")
      key = view |> element("#study") |> render() |> data_key()

      render_hook(view, "rate", %{"rating" => "3", "key" => key})
      assert has_element?(view, "#card-front", "사과")

      render_hook(view, "flip", %{})
      render_hook(view, "rate", %{"rating" => "3", "key" => "0-recognition"})
      render_hook(view, "rate", %{"rating" => "9", "key" => key})
      assert has_element?(view, "#card-front", "사과")
      assert Repo.aggregate(Card, :count) == 0
      assert Repo.get_by(Card, user_id: user.id) == nil
    end

    test "undo brings back the previous card", %{conn: conn, user: user} do
      {:ok, view, _html} = live(conn, ~p"/study")
      render_hook(view, "flip", %{})
      rate(view, 1)
      assert has_element?(view, "#card-front", "물")

      view |> element("#undo") |> render_click()

      assert has_element?(view, "#card-front", "사과")
      refute has_element?(view, "#card-answer")
      refute has_element?(view, "#undo")
      assert Repo.get_by(Card, user_id: user.id) == nil
    end

    test "undo takes the rating out of the session stats", %{conn: conn, scope: scope} do
      {:ok, _} = SRS.update_settings(scope, %{daily_new_limit: 1})
      {:ok, view, _html} = live(conn, ~p"/study")

      render_hook(view, "flip", %{})
      rate(view, 1)
      view |> element("#undo") |> render_click()
      render_hook(view, "flip", %{})
      rate(view, 4)

      assert has_element?(view, "#session-stats", "Cards 1")
      assert has_element?(view, "#session-stats", "100%")
    end

    test "resuming after navigating away keeps the whole day's stats", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/study?deck=food")

      render_hook(view, "flip", %{})
      rate(view, 4)
      assert has_element?(view, "#card-front", "물")

      # Navigating back to the study page, e.g. via the browser back button,
      # tears down and remounts the LiveView.
      {:ok, view, _html} = live(conn, ~p"/study?deck=food")

      render_hook(view, "flip", %{})
      rate(view, 4)

      assert has_element?(view, "#session-done", "Nice work!")
      assert has_element?(view, "#session-stats", "Cards 2")
    end

    test "shows a summary when the session is done", %{conn: conn, scope: scope} do
      {:ok, _} = SRS.update_settings(scope, %{daily_new_limit: 1})
      {:ok, view, _html} = live(conn, ~p"/study")

      render_hook(view, "flip", %{})
      # Easy graduates the card straight to review, so nothing is left today.
      rate(view, 4)

      assert has_element?(view, "#session-done", "Nice work!")
      assert has_element?(view, "#session-stats", "100%")
      refute has_element?(view, "#flashcard")
    end

    test "explains when the daily new-card limit stops a session", %{conn: conn, scope: scope} do
      {:ok, _} = SRS.update_settings(scope, %{daily_new_limit: 1})
      {:ok, view, _html} = live(conn, ~p"/study")
      render_hook(view, "flip", %{})
      rate(view, 4)

      assert has_element?(view, "#session-done", "Nice work!")
      assert has_element?(view, "#limit-notice-new", "limit of 1 new card")
      assert has_element?(view, "#limit-notice a[href='/study/settings']")
      refute has_element?(view, "#limit-notice-review")

      # Studying another deck once the shared limit is used up
      phrases = deck_fixture(slug: "phrases", title: "Phrases", kind: :phrases)
      SRS.enroll_deck(scope, phrases)
      item_fixture(phrases, korean: "안녕하세요", kind: :phrase)

      {:ok, view, _html} = live(conn, ~p"/study?deck=phrases")
      assert has_element?(view, "#session-done", "Daily limit reached")
      assert has_element?(view, "#limit-notice-new")
    end

    test "phrase cards give the speech level and the situation", %{
      conn: conn,
      user: user,
      scope: scope
    } do
      restaurant = deck_fixture(slug: "study-restaurant", title: "Restaurant", kind: :phrases)
      SRS.enroll_deck(scope, restaurant)

      request =
        item_fixture(restaurant,
          kind: :phrase,
          korean: "물 좀 주세요",
          meaning: "could I have some water?",
          metadata: %{"politeness" => "polite", "context" => "Asking a server for water."}
        )

      {:ok, view, _html} = live(conn, ~p"/study?deck=study-restaurant")
      assert has_element?(view, "#card-front", "물 좀 주세요")
      render_hook(view, "flip", %{})
      assert has_element?(view, "#card-answer", "Polite")
      assert has_element?(view, "#card-answer #card-context", "Asking a server for water.")

      # The next day brings the recall direction, where the situation is the
      # only thing telling this "water" apart from the word for water.
      two_days_ago = DateTime.add(DateTime.utc_now(:second), -2, :day)

      card_fixture(user, request,
        introduced_at: two_days_ago,
        due: DateTime.add(two_days_ago, 30, :day)
      )

      {:ok, view, _html} = live(conn, ~p"/study?deck=study-restaurant")
      assert has_element?(view, "#card-front", "could I have some water?")
      assert has_element?(view, "#card-front #card-context", "Asking a server for water.")
      assert has_element?(view, "#card-front", "Polite")
    end

    test "recall cards show the meaning first", %{
      conn: conn,
      user: user,
      apple: apple,
      water: water
    } do
      two_days_ago = DateTime.add(DateTime.utc_now(:second), -2, :day)

      card_fixture(user, apple,
        introduced_at: two_days_ago,
        due: DateTime.add(two_days_ago, 30, :day)
      )

      card_fixture(user, water,
        introduced_at: two_days_ago,
        due: DateTime.add(two_days_ago, 30, :day)
      )

      {:ok, view, _html} = live(conn, ~p"/study")

      assert has_element?(view, "#flashcard", "How do you say this in Korean?")
      assert has_element?(view, "#card-front", "apple")
      refute has_element?(view, "#card-front", "사과")

      render_hook(view, "flip", %{})
      assert has_element?(view, "#card-answer", "사과")
      assert has_element?(view, "#card-answer [data-primary-speak][data-text='사과']")
    end

    # Tests tagged :typed_answers type their answers, with apple and water
    # due as recall cards.
    defp typed_recall_cards(%{scope: scope, user: user, apple: apple, water: water}) do
      {:ok, _} = SRS.update_settings(scope, %{typed_answers: true})
      two_days_ago = DateTime.add(DateTime.utc_now(:second), -2, :day)

      for item <- [apple, water] do
        card_fixture(user, item,
          introduced_at: two_days_ago,
          due: DateTime.add(two_days_ago, 30, :day)
        )
      end

      :ok
    end

    @tag :typed_answers
    test "typed answers mark the letter that was wrong and suggest Again", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/study")
      assert has_element?(view, "#card-front", "apple")
      refute has_element?(view, "#card-answer")

      view |> form("#answer-form", answer: %{text: "사가"}) |> render_submit()

      assert has_element?(view, "#answer-result[data-verdict='wrong']")
      assert has_element?(view, "#answer-diff", "사가")
      assert has_element?(view, "#answer-letters", "vowel ㅘ, not ㅏ")
      assert has_element?(view, "#card-answer", "사과")
      assert has_element?(view, "#study[data-suggested='1']")
      assert has_element?(view, "#rate-1[data-suggested]")
      refute has_element?(view, "#answer-form")
    end

    @tag :typed_answers
    test "typed answers accept a correct answer and suggest Good", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/study")
      view |> form("#answer-form", answer: %{text: " 사과. "}) |> render_submit()

      assert has_element?(view, "#answer-result[data-verdict='correct']")
      assert has_element?(view, "#study[data-suggested='3']")

      # The next recall card starts with an empty box.
      view |> element("#rate-3") |> render_click()
      assert has_element?(view, "#card-front", "water")
      assert has_element?(view, "#answer-input[value='']")
    end

    @tag :typed_answers
    test "an empty typed answer or I don't know just shows the answer", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/study")
      view |> form("#answer-form", answer: %{text: "  "}) |> render_submit()

      assert has_element?(view, "#card-answer", "사과")
      refute has_element?(view, "#answer-result")
      # Not knowing is a failed recall, so Enter must not pass the card.
      assert has_element?(view, "#study[data-suggested='1']")
      assert has_element?(view, "#rate-1[data-suggested]")

      view |> element("#rate-3") |> render_click()
      view |> element("#show-answer") |> render_click()
      assert has_element?(view, "#card-answer", "물")
      refute has_element?(view, "#answer-result")
      assert has_element?(view, "#study[data-suggested='1']")
    end

    test "untyped cards suggest no rating", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/study")
      view |> element("#show-answer") |> render_click()

      refute has_element?(view, "#study[data-suggested]")
      refute has_element?(view, "#rating-buttons [data-suggested]")
    end

    @tag :typed_answers
    test "ignores a typed answer for another card", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/study")
      render_hook(view, "answer", %{"answer" => %{"text" => "사과", "key" => "0-recall"}})

      refute has_element?(view, "#card-answer")
      assert has_element?(view, "#answer-form")
    end

    @tag :typed_answers
    test "typed answers only apply to recall cards", %{conn: conn, deck: deck} do
      item_fixture(deck, position: 3, korean: "밥", meaning: "rice")
      {:ok, view, _html} = live(conn, ~p"/study")

      # A new recognition card is introduced ahead of the recall cards.
      assert has_element?(view, "#card-front", "밥")
      refute has_element?(view, "#answer-form")
      assert has_element?(view, "#show-answer", "Show answer")
    end

    @tag :typed_answers
    test "typed answers show correct spaces as spaces", %{conn: conn, scope: scope, user: user} do
      greetings = deck_fixture(slug: "greetings", title: "Greetings", kind: :phrases)
      SRS.enroll_deck(scope, greetings)
      name = item_fixture(greetings, kind: :phrase, korean: "이름이 뭐예요?", meaning: "your name?")
      two_days_ago = DateTime.add(DateTime.utc_now(:second), -2, :day)

      card_fixture(user, name,
        introduced_at: two_days_ago,
        due: DateTime.add(two_days_ago, 30, :day)
      )

      {:ok, view, _html} = live(conn, ~p"/study?deck=greetings")
      view |> form("#answer-form", answer: %{text: "이름이 머예요"}) |> render_submit()

      assert has_element?(view, "#answer-diff", "이름이 머예요")
      refute has_element?(view, "#answer-diff", "␣")
    end

    test "cloze cards blank out the grammar and reveal it on the answer", %{
      conn: conn,
      scope: scope,
      deck: deck
    } do
      SRS.unenroll_deck(scope, deck)
      sentences = deck_fixture(slug: "grammar-basics", title: "Basics", kind: :sentences)
      SRS.enroll_deck(scope, sentences)
      point = grammar_point_fixture()
      example_fixture(sentences, point)
      {:ok, _} = Hanguko.Content.mark_grammar_learned(scope, point)

      {:ok, view, _html} = live(conn, ~p"/study")

      assert has_element?(view, "#flashcard", "Which grammar fills the gap?")
      assert has_element?(view, "#card-front", "한국에 가")
      assert has_element?(view, "#card-front", "I want to go to Korea.")
      refute has_element?(view, "#card-front", "가고 싶어요")

      render_hook(view, "flip", %{})
      assert has_element?(view, "#card-answer mark", "고 싶어요")
      assert has_element?(view, "#card-answer [data-primary-speak][data-text='한국에 가고 싶어요.']")
    end

    test "can study a single deck", %{conn: conn, scope: scope} do
      places = deck_fixture(slug: "places", title: "Places", position: 99)
      SRS.enroll_deck(scope, places)
      item_fixture(places, korean: "집", meaning: "house")

      {:ok, view, _html} = live(conn, ~p"/study?deck=places")

      assert has_element?(view, "#card-front", "집")
      assert has_element?(view, "#count-new", "1")
      assert has_element?(view, "#end-session", "Places")
    end

    test "asks users without decks to pick some", %{conn: conn, scope: scope, deck: deck} do
      SRS.unenroll_deck(scope, deck)
      {:ok, view, _html} = live(conn, ~p"/study")

      assert has_element?(view, "#session-done a[href='/decks']")
    end
  end
end
