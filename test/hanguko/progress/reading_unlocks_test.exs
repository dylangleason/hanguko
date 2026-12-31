defmodule Hanguko.Progress.ReadingUnlocksTest do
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

  describe "unmet_reading_dependencies/2" do
    test "a reading with no dependencies has nothing unmet", %{
      scope: scope,
      deck: deck
    } do
      reading = reading_fixture(deck)

      assert Progress.unmet_reading_dependencies(scope, [reading]) == %{
               reading.id => %{unmet?: false, items: [], grammar_points: []}
             }
    end

    test "an item dependency with no card is unmet", %{scope: scope, deck: deck} do
      reading = reading_fixture(deck)
      item = item_fixture(deck)
      reading_item_dependency_fixture(reading, item)

      assert Progress.unmet_reading_dependencies(scope, [reading]) == %{
               reading.id => %{unmet?: true, items: [item], grammar_points: []}
             }
    end

    test "a card in review state reaches the Learned State", %{scope: scope, deck: deck} do
      reading = reading_fixture(deck)
      item = item_fixture(deck)
      reading_item_dependency_fixture(reading, item)
      card_fixture(scope.user, item, state: :review)

      assert Progress.unmet_reading_dependencies(scope, [reading]) == %{
               reading.id => %{unmet?: false, items: [], grammar_points: []}
             }
    end

    test "a card in relearning state reaches the Learned State", %{scope: scope, deck: deck} do
      reading = reading_fixture(deck)
      item = item_fixture(deck)
      reading_item_dependency_fixture(reading, item)
      card_fixture(scope.user, item, state: :relearning)

      assert Progress.unmet_reading_dependencies(scope, [reading]) == %{
               reading.id => %{unmet?: false, items: [], grammar_points: []}
             }
    end

    test "a card still in the learning steps has not reached the Learned State", %{
      scope: scope,
      deck: deck
    } do
      reading = reading_fixture(deck)
      item = item_fixture(deck)
      reading_item_dependency_fixture(reading, item)
      card_fixture(scope.user, item, state: :learning, step: 1)

      assert Progress.unmet_reading_dependencies(scope, [reading]) == %{
               reading.id => %{unmet?: true, items: [item], grammar_points: []}
             }
    end

    test "any one card of an item reaching the Learned State is enough", %{
      scope: scope,
      deck: deck
    } do
      reading = reading_fixture(deck)
      item = item_fixture(deck)
      reading_item_dependency_fixture(reading, item)
      card_fixture(scope.user, item, template: :recognition, state: :review)
      card_fixture(scope.user, item, template: :recall, state: :learning)

      assert Progress.unmet_reading_dependencies(scope, [reading]) == %{
               reading.id => %{unmet?: false, items: [], grammar_points: []}
             }
    end

    test "another learner's card does not reach this learner's Learned State", %{
      scope: scope,
      deck: deck
    } do
      reading = reading_fixture(deck)
      item = item_fixture(deck)
      reading_item_dependency_fixture(reading, item)
      card_fixture(user_fixture(), item, state: :review)

      assert Progress.unmet_reading_dependencies(scope, [reading]) == %{
               reading.id => %{unmet?: true, items: [item], grammar_points: []}
             }
    end

    test "a grammar dependency without progress is unmet", %{scope: scope, deck: deck} do
      reading = reading_fixture(deck)
      point = grammar_point_fixture()
      reading_grammar_dependency_fixture(reading, point)

      assert Progress.unmet_reading_dependencies(scope, [reading]) == %{
               reading.id => %{unmet?: true, items: [], grammar_points: [point]}
             }
    end

    test "marking a grammar point learned reaches the Learned State", %{
      scope: scope,
      deck: deck
    } do
      reading = reading_fixture(deck)
      point = grammar_point_fixture()
      reading_grammar_dependency_fixture(reading, point)
      Content.mark_grammar_learned(scope, point)

      assert Progress.unmet_reading_dependencies(scope, [reading]) == %{
               reading.id => %{unmet?: false, items: [], grammar_points: []}
             }
    end

    test "unmet dependencies of several readings are reported per reading", %{
      scope: scope,
      deck: deck
    } do
      item = item_fixture(deck)
      point = grammar_point_fixture()
      first = reading_fixture(deck, slug: "first")
      second = reading_fixture(deck, slug: "second")
      reading_item_dependency_fixture(first, item)
      reading_grammar_dependency_fixture(second, point)

      assert Progress.unmet_reading_dependencies(scope, [first, second]) == %{
               first.id => %{unmet?: true, items: [item], grammar_points: []},
               second.id => %{unmet?: true, items: [], grammar_points: [point]}
             }
    end

    test "an anonymous visitor has learned nothing", %{deck: deck} do
      reading = reading_fixture(deck)
      item = item_fixture(deck)
      reading_item_dependency_fixture(reading, item)

      assert Progress.unmet_reading_dependencies(nil, [reading]) == %{
               reading.id => %{unmet?: true, items: [item], grammar_points: []}
             }
    end
  end

  describe "ready_to_read/1" do
    test "lists readings whose dependencies are all met and that aren't completed", %{
      scope: scope,
      deck: deck
    } do
      item = item_fixture(deck)
      ready = reading_fixture(deck, slug: "ready", position: 1)
      reading_item_dependency_fixture(ready, item)
      card_fixture(scope.user, item, state: :review)

      locked = reading_fixture(deck, slug: "locked", position: 2)
      reading_item_dependency_fixture(locked, item_fixture(deck))

      completed = reading_fixture(deck, slug: "completed", position: 3)
      reading_completion_fixture(scope.user, completed)

      free = reading_fixture(deck, slug: "free", position: 4)

      assert Enum.map(Progress.ready_to_read(scope), & &1.id) == [ready.id, free.id]
    end

    test "preloads each ready reading's deck", %{scope: scope, deck: deck} do
      reading_fixture(deck)

      assert [reading] = Progress.ready_to_read(scope)
      assert reading.deck.id == deck.id
    end

    test "lists nothing for a learner who has learned no dependencies", %{
      scope: scope,
      deck: deck
    } do
      reading = reading_fixture(deck)
      item = item_fixture(deck)
      reading_item_dependency_fixture(reading, item)
      card_fixture(scope.user, item, state: :learning)

      assert Progress.ready_to_read(scope) == []
    end

    test "an anonymous visitor is offered only dependency-free readings", %{deck: deck} do
      free = reading_fixture(deck, slug: "free")
      gated = reading_fixture(deck, slug: "gated")
      reading_item_dependency_fixture(gated, item_fixture(deck))

      assert Enum.map(Progress.ready_to_read(nil), & &1.id) == [free.id]
    end

    test "retired readings are never ready", %{scope: scope, deck: deck} do
      reading_fixture(deck, slug: "retired", retired: true)

      assert Progress.ready_to_read(scope) == []
    end
  end
end
