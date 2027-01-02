defmodule Hanguko.Progress.DialogueCompletionsTest do
  use Hanguko.DataCase, async: true

  import Hanguko.AccountsFixtures
  import Hanguko.ContentFixtures
  import Hanguko.SRSFixtures

  alias Hanguko.{Content, Progress, SRS}
  alias Hanguko.Progress.DialogueCompletion
  alias Hanguko.SRS.{Queue, ReviewLog}

  # Noon in Seoul on Tuesday 15 September 2026.
  @now ~U[2026-09-15 03:00:00Z]

  setup do
    scope = user_scope_fixture()
    deck = deck_fixture()
    dialogue = dialogue_fixture(deck)

    %{scope: scope, deck: deck, dialogue: dialogue}
  end

  describe "mark_dialogue_complete/3" do
    test "marks a dialogue as complete at the given time", %{scope: scope, dialogue: dialogue} do
      assert {:ok, %DialogueCompletion{} = completion} =
               Progress.mark_dialogue_complete(scope, dialogue, @now)

      assert completion.user_id == scope.user.id
      assert completion.dialogue_id == dialogue.id
      assert completion.completed_at == @now
    end

    test "accepts a dialogue id as well as a dialogue", %{scope: scope, dialogue: dialogue} do
      assert {:ok, completion} = Progress.mark_dialogue_complete(scope, dialogue.id, @now)

      assert completion.dialogue_id == dialogue.id
    end

    test "returns a changeset error when the completion already exists", %{
      scope: scope,
      dialogue: dialogue
    } do
      assert {:ok, _} = Progress.mark_dialogue_complete(scope, dialogue, @now)

      assert {:error, %Ecto.Changeset{} = changeset} =
               Progress.mark_dialogue_complete(scope, dialogue, @now)

      assert changeset.errors != []
    end

    test "returns a changeset error when the dialogue does not exist", %{scope: scope} do
      assert {:error, %Ecto.Changeset{} = changeset} =
               Progress.mark_dialogue_complete(scope, -1, @now)

      assert {_, opts} = changeset.errors[:dialogue_id]
      assert opts[:constraint] == :foreign
    end

    test "defaults completed_at to the current time", %{scope: scope, dialogue: dialogue} do
      assert {:ok, completion} = Progress.mark_dialogue_complete(scope, dialogue)

      assert %DateTime{} = completion.completed_at
    end

    test "returns an error for an anonymous visitor", %{dialogue: dialogue} do
      assert {:error, :unauthenticated} = Progress.mark_dialogue_complete(nil, dialogue, @now)
    end
  end

  describe "get_dialogue_completion/2" do
    test "returns completion when dialogue is completed", %{scope: scope, dialogue: dialogue} do
      dialogue_completion_fixture(scope.user, dialogue, completed_at: @now)

      completion = Progress.get_dialogue_completion(scope, dialogue)

      assert completion.user_id == scope.user.id
      assert completion.dialogue_id == dialogue.id
    end

    test "returns nil when dialogue is not completed", %{scope: scope, dialogue: dialogue} do
      assert Progress.get_dialogue_completion(scope, dialogue) == nil
    end

    test "returns nil for an anonymous visitor", %{dialogue: dialogue} do
      assert Progress.get_dialogue_completion(nil, dialogue) == nil
    end
  end

  describe "dialogue_completed?/2" do
    test "returns true when dialogue is completed", %{scope: scope, dialogue: dialogue} do
      dialogue_completion_fixture(scope.user, dialogue, completed_at: @now)

      assert Progress.dialogue_completed?(scope, dialogue) == true
    end

    test "returns false when dialogue is not completed", %{scope: scope, dialogue: dialogue} do
      assert Progress.dialogue_completed?(scope, dialogue) == false
    end

    test "returns false for an anonymous visitor", %{dialogue: dialogue} do
      assert Progress.dialogue_completed?(nil, dialogue) == false
    end
  end

  describe "list_completed_dialogue_ids/1" do
    test "returns list of completed dialogue IDs", %{scope: scope, dialogue: dialogue} do
      dialogue_completion_fixture(scope.user, dialogue, completed_at: @now)

      assert Progress.list_completed_dialogue_ids(scope) == [dialogue.id]
    end

    test "returns empty list when no dialogues completed", %{scope: scope} do
      assert Progress.list_completed_dialogue_ids(scope) == []
    end

    test "returns all completed dialogue IDs when multiple are completed", %{
      scope: scope,
      dialogue: dialogue,
      deck: deck
    } do
      dialogue2 = dialogue_fixture(deck)

      dialogue_completion_fixture(scope.user, dialogue, completed_at: @now)
      dialogue_completion_fixture(scope.user, dialogue2, completed_at: @now)

      completed_ids = Progress.list_completed_dialogue_ids(scope)

      assert Enum.sort(completed_ids) == Enum.sort([dialogue.id, dialogue2.id])
    end

    test "returns empty list for an anonymous visitor" do
      assert Progress.list_completed_dialogue_ids(nil) == []
    end
  end

  describe "unmark_dialogue_complete/2" do
    test "removes the completion record", %{scope: scope, dialogue: dialogue} do
      dialogue_completion_fixture(scope.user, dialogue, completed_at: @now)
      assert Progress.dialogue_completed?(scope, dialogue) == true

      assert {:ok, 1} = Progress.unmark_dialogue_complete(scope, dialogue)
      assert Progress.dialogue_completed?(scope, dialogue) == false
    end

    test "returns 0 when dialogue was not completed", %{scope: scope, dialogue: dialogue} do
      assert {:ok, 0} = Progress.unmark_dialogue_complete(scope, dialogue)
    end

    test "returns an error for an anonymous visitor", %{dialogue: dialogue} do
      assert {:error, :unauthenticated} = Progress.unmark_dialogue_complete(nil, dialogue)
    end
  end

  describe "SRS independence" do
    test "completion creates no cards or review logs and leaves SRS state unchanged", %{
      scope: scope,
      deck: deck,
      dialogue: dialogue
    } do
      SRS.enroll_deck(scope, deck)
      item = item_fixture(deck)
      card = card_fixture(scope.user, item, now: @now)
      review_log_fixture(scope.user, card, @now)

      queue_before = SRS.study_queue(scope, @now)
      summary_before = SRS.summary(scope, @now)
      cards_before = SRS.browse_cards(scope).total
      review_logs_before = Repo.aggregate(ReviewLog, :count)

      assert {:ok, _} = Progress.mark_dialogue_complete(scope, dialogue, @now)

      assert Queue.entries(SRS.study_queue(scope, @now)) == Queue.entries(queue_before)
      assert SRS.summary(scope, @now) == summary_before
      assert SRS.browse_cards(scope).total == cards_before
      assert Repo.aggregate(ReviewLog, :count) == review_logs_before
      assert Content.get_dialogue_by_slug!(dialogue.slug).id == dialogue.id
    end
  end
end
