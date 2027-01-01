defmodule Hanguko.Progress.DialogueUnlocksTest do
  use Hanguko.DataCase, async: true

  import Hanguko.AccountsFixtures
  import Hanguko.ContentFixtures
  import Hanguko.SRSFixtures

  alias Hanguko.{Content, Progress}

  setup do
    scope = user_scope_fixture()
    deck = deck_fixture()

    %{scope: scope, deck: deck}
  end

  describe "unmet_dialogue_dependencies/2" do
    test "a dialogue with no dependencies has nothing unmet", %{
      scope: scope,
      deck: deck
    } do
      dialogue = dialogue_fixture(deck)

      assert Progress.unmet_dialogue_dependencies(scope, [dialogue]) == %{
               dialogue.id => %{unmet?: false, items: [], grammar_points: []}
             }
    end

    test "an item dependency with no card is unmet", %{scope: scope, deck: deck} do
      dialogue = dialogue_fixture(deck)
      item = item_fixture(deck)
      dialogue_item_dependency_fixture(dialogue, item)

      assert Progress.unmet_dialogue_dependencies(scope, [dialogue]) == %{
               dialogue.id => %{unmet?: true, items: [item], grammar_points: []}
             }
    end

    test "a card in review state reaches the Learned State", %{scope: scope, deck: deck} do
      dialogue = dialogue_fixture(deck)
      item = item_fixture(deck)
      dialogue_item_dependency_fixture(dialogue, item)
      card_fixture(scope.user, item, state: :review)

      assert Progress.unmet_dialogue_dependencies(scope, [dialogue]) == %{
               dialogue.id => %{unmet?: false, items: [], grammar_points: []}
             }
    end

    test "a card in relearning state reaches the Learned State", %{scope: scope, deck: deck} do
      dialogue = dialogue_fixture(deck)
      item = item_fixture(deck)
      dialogue_item_dependency_fixture(dialogue, item)
      card_fixture(scope.user, item, state: :relearning)

      assert Progress.unmet_dialogue_dependencies(scope, [dialogue]) == %{
               dialogue.id => %{unmet?: false, items: [], grammar_points: []}
             }
    end

    test "a card still in the learning steps has not reached the Learned State", %{
      scope: scope,
      deck: deck
    } do
      dialogue = dialogue_fixture(deck)
      item = item_fixture(deck)
      dialogue_item_dependency_fixture(dialogue, item)
      card_fixture(scope.user, item, state: :learning, step: 1)

      assert Progress.unmet_dialogue_dependencies(scope, [dialogue]) == %{
               dialogue.id => %{unmet?: true, items: [item], grammar_points: []}
             }
    end

    test "a grammar dependency without progress is unmet", %{scope: scope, deck: deck} do
      dialogue = dialogue_fixture(deck)
      point = grammar_point_fixture()
      dialogue_grammar_dependency_fixture(dialogue, point)

      assert Progress.unmet_dialogue_dependencies(scope, [dialogue]) == %{
               dialogue.id => %{unmet?: true, items: [], grammar_points: [point]}
             }
    end

    test "marking a grammar point learned reaches the Learned State", %{
      scope: scope,
      deck: deck
    } do
      dialogue = dialogue_fixture(deck)
      point = grammar_point_fixture()
      dialogue_grammar_dependency_fixture(dialogue, point)
      Content.mark_grammar_learned(scope, point)

      assert Progress.unmet_dialogue_dependencies(scope, [dialogue]) == %{
               dialogue.id => %{unmet?: false, items: [], grammar_points: []}
             }
    end

    test "unmet dependencies of several dialogues are reported per dialogue", %{
      scope: scope,
      deck: deck
    } do
      item = item_fixture(deck)
      point = grammar_point_fixture()
      first = dialogue_fixture(deck, slug: "first")
      second = dialogue_fixture(deck, slug: "second")
      dialogue_item_dependency_fixture(first, item)
      dialogue_grammar_dependency_fixture(second, point)

      assert Progress.unmet_dialogue_dependencies(scope, [first, second]) == %{
               first.id => %{unmet?: true, items: [item], grammar_points: []},
               second.id => %{unmet?: true, items: [], grammar_points: [point]}
             }
    end

    test "an anonymous visitor has learned nothing", %{deck: deck} do
      dialogue = dialogue_fixture(deck)
      item = item_fixture(deck)
      dialogue_item_dependency_fixture(dialogue, item)

      assert Progress.unmet_dialogue_dependencies(nil, [dialogue]) == %{
               dialogue.id => %{unmet?: true, items: [item], grammar_points: []}
             }
    end
  end

  describe "ready_to_read_dialogues/1" do
    test "lists dialogues whose dependencies are all met and that aren't completed", %{
      scope: scope,
      deck: deck
    } do
      item = item_fixture(deck)
      ready = dialogue_fixture(deck, slug: "ready", position: 1)
      dialogue_item_dependency_fixture(ready, item)
      card_fixture(scope.user, item, state: :review)

      locked = dialogue_fixture(deck, slug: "locked", position: 2)
      dialogue_item_dependency_fixture(locked, item_fixture(deck))

      completed = dialogue_fixture(deck, slug: "completed", position: 3)
      dialogue_completion_fixture(scope.user, completed)

      free = dialogue_fixture(deck, slug: "free", position: 4)

      assert Enum.map(Progress.ready_to_read_dialogues(scope), & &1.id) == [ready.id, free.id]
    end

    test "preloads each ready dialogue's deck", %{scope: scope, deck: deck} do
      dialogue_fixture(deck)

      assert [dialogue] = Progress.ready_to_read_dialogues(scope)
      assert dialogue.deck.id == deck.id
    end

    test "lists nothing for a learner who has learned no dependencies", %{
      scope: scope,
      deck: deck
    } do
      dialogue = dialogue_fixture(deck)
      item = item_fixture(deck)
      dialogue_item_dependency_fixture(dialogue, item)
      card_fixture(scope.user, item, state: :learning)

      assert Progress.ready_to_read_dialogues(scope) == []
    end

    test "an anonymous visitor is offered only dependency-free dialogues", %{deck: deck} do
      free = dialogue_fixture(deck, slug: "free")
      gated = dialogue_fixture(deck, slug: "gated")
      dialogue_item_dependency_fixture(gated, item_fixture(deck))

      assert Enum.map(Progress.ready_to_read_dialogues(nil), & &1.id) == [free.id]
    end

    test "retired dialogues are never ready", %{scope: scope, deck: deck} do
      dialogue_fixture(deck, slug: "retired", retired: true)

      assert Progress.ready_to_read_dialogues(scope) == []
    end
  end
end
