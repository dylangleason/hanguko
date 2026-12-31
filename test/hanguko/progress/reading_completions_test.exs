defmodule Hanguko.Progress.ReadingCompletionsTest do
  use Hanguko.DataCase, async: true

  import Hanguko.AccountsFixtures
  import Hanguko.ContentFixtures
  import Hanguko.SRSFixtures

  alias Hanguko.{Content, Progress, SRS}
  alias Hanguko.Progress.ReadingCompletion
  alias Hanguko.SRS.{Queue, ReviewLog}

  # Noon in Seoul on Tuesday 15 September 2026.
  @now ~U[2026-09-15 03:00:00Z]

  setup do
    scope = user_scope_fixture()
    deck = deck_fixture()
    reading = reading_fixture(deck)

    %{scope: scope, deck: deck, reading: reading}
  end

  describe "mark_reading_complete/3" do
    test "marks a reading as complete at the given time", %{scope: scope, reading: reading} do
      assert {:ok, %ReadingCompletion{} = completion} =
               Progress.mark_reading_complete(scope, reading, @now)

      assert completion.user_id == scope.user.id
      assert completion.reading_id == reading.id
      assert completion.completed_at == @now
    end

    test "accepts a reading id as well as a reading", %{scope: scope, reading: reading} do
      assert {:ok, completion} = Progress.mark_reading_complete(scope, reading.id, @now)

      assert completion.reading_id == reading.id
    end

    test "returns a changeset error when the completion already exists", %{
      scope: scope,
      reading: reading
    } do
      assert {:ok, _} = Progress.mark_reading_complete(scope, reading, @now)

      assert {:error, %Ecto.Changeset{} = changeset} =
               Progress.mark_reading_complete(scope, reading, @now)

      assert changeset.errors != []
    end

    test "returns a changeset error when the reading does not exist", %{scope: scope} do
      assert {:error, %Ecto.Changeset{} = changeset} =
               Progress.mark_reading_complete(scope, -1, @now)

      assert {_, opts} = changeset.errors[:reading_id]
      assert opts[:constraint] == :foreign
    end

    test "defaults completed_at to the current time", %{scope: scope, reading: reading} do
      assert {:ok, completion} = Progress.mark_reading_complete(scope, reading)

      assert %DateTime{} = completion.completed_at
    end

    test "returns an error for an anonymous visitor", %{reading: reading} do
      assert {:error, :unauthenticated} = Progress.mark_reading_complete(nil, reading, @now)
    end
  end

  describe "get_reading_completion/2" do
    test "returns completion when reading is completed", %{scope: scope, reading: reading} do
      reading_completion_fixture(scope.user, reading, completed_at: @now)

      completion = Progress.get_reading_completion(scope, reading)

      assert completion.user_id == scope.user.id
      assert completion.reading_id == reading.id
    end

    test "returns nil when reading is not completed", %{scope: scope, reading: reading} do
      assert Progress.get_reading_completion(scope, reading) == nil
    end

    test "returns nil for an anonymous visitor", %{reading: reading} do
      assert Progress.get_reading_completion(nil, reading) == nil
    end
  end

  describe "reading_completed?/2" do
    test "returns true when reading is completed", %{scope: scope, reading: reading} do
      reading_completion_fixture(scope.user, reading, completed_at: @now)

      assert Progress.reading_completed?(scope, reading) == true
    end

    test "returns false when reading is not completed", %{scope: scope, reading: reading} do
      assert Progress.reading_completed?(scope, reading) == false
    end

    test "returns false for an anonymous visitor", %{reading: reading} do
      assert Progress.reading_completed?(nil, reading) == false
    end
  end

  describe "list_completed_reading_ids/1" do
    test "returns list of completed reading IDs", %{scope: scope, reading: reading} do
      reading_completion_fixture(scope.user, reading, completed_at: @now)

      assert Progress.list_completed_reading_ids(scope) == [reading.id]
    end

    test "returns empty list when no readings completed", %{scope: scope} do
      assert Progress.list_completed_reading_ids(scope) == []
    end

    test "returns all completed reading IDs when multiple are completed", %{
      scope: scope,
      reading: reading,
      deck: deck
    } do
      reading2 = reading_fixture(deck)

      reading_completion_fixture(scope.user, reading, completed_at: @now)
      reading_completion_fixture(scope.user, reading2, completed_at: @now)

      completed_ids = Progress.list_completed_reading_ids(scope)

      assert Enum.sort(completed_ids) == Enum.sort([reading.id, reading2.id])
    end

    test "returns empty list for an anonymous visitor" do
      assert Progress.list_completed_reading_ids(nil) == []
    end
  end

  describe "unmark_reading_complete/2" do
    test "removes the completion record", %{scope: scope, reading: reading} do
      reading_completion_fixture(scope.user, reading, completed_at: @now)
      assert Progress.reading_completed?(scope, reading) == true

      assert {:ok, 1} = Progress.unmark_reading_complete(scope, reading)
      assert Progress.reading_completed?(scope, reading) == false
    end

    test "returns 0 when reading was not completed", %{scope: scope, reading: reading} do
      assert {:ok, 0} = Progress.unmark_reading_complete(scope, reading)
    end

    test "returns an error for an anonymous visitor", %{reading: reading} do
      assert {:error, :unauthenticated} = Progress.unmark_reading_complete(nil, reading)
    end
  end

  describe "SRS independence" do
    test "completion creates no cards or review logs and leaves SRS state unchanged", %{
      scope: scope,
      deck: deck,
      reading: reading
    } do
      SRS.enroll_deck(scope, deck)
      item = item_fixture(deck)
      card = card_fixture(scope.user, item, now: @now)
      review_log_fixture(scope.user, card, @now)

      queue_before = SRS.study_queue(scope, @now)
      summary_before = SRS.summary(scope, @now)
      cards_before = SRS.browse_cards(scope).total
      review_logs_before = Repo.aggregate(ReviewLog, :count)

      assert {:ok, _} = Progress.mark_reading_complete(scope, reading, @now)

      assert Queue.entries(SRS.study_queue(scope, @now)) == Queue.entries(queue_before)
      assert SRS.summary(scope, @now) == summary_before
      assert SRS.browse_cards(scope).total == cards_before
      assert Repo.aggregate(ReviewLog, :count) == review_logs_before
      assert Content.get_reading_by_slug!(reading.slug).id == reading.id
    end
  end
end
