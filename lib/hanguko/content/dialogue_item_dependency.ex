defmodule Hanguko.Content.DialogueItemDependency do
  @moduledoc """
  One vocabulary item a dialogue requires before it unlocks.

  A dialogue is locked until every item it depends on is in the learner's
  **Learned State** (see `Hanguko.Progress`): they own a card for the item in
  `review` or `relearning` state. The junction row is written only by
  `Hanguko.Content.Importer`, from the dialogue's `dependencies:` in its pack,
  and the foreign keys restrict, so an item a dialogue depends on can never be
  deleted out from under it.
  """
  use Ecto.Schema

  schema "dialogue_item_dependencies" do
    belongs_to :dialogue, Hanguko.Content.Dialogue
    belongs_to :item, Hanguko.Content.Item

    timestamps(type: :utc_datetime)
  end
end
