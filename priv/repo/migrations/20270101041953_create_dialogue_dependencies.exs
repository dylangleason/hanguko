defmodule Hanguko.Repo.Migrations.CreateDialogueDependencies do
  use Ecto.Migration

  # What a dialogue requires before it unlocks: vocabulary items and grammar
  # points, one junction table each, exactly as for readings. The foreign keys
  # restrict, so curriculum a dialogue depends on can never be deleted out
  # from under it.
  def change do
    create table(:dialogue_item_dependencies) do
      add :dialogue_id, references(:dialogues, on_delete: :restrict), null: false
      add :item_id, references(:items, on_delete: :restrict), null: false

      timestamps(type: :utc_datetime)
    end

    create unique_index(:dialogue_item_dependencies, [:dialogue_id, :item_id],
             name: :dialogue_item_dependencies_dialogue_id_item_id
           )

    create index(:dialogue_item_dependencies, [:item_id])

    create table(:dialogue_grammar_dependencies) do
      add :dialogue_id, references(:dialogues, on_delete: :restrict), null: false
      add :grammar_point_id, references(:grammar_points, on_delete: :restrict), null: false

      timestamps(type: :utc_datetime)
    end

    create unique_index(:dialogue_grammar_dependencies, [:dialogue_id, :grammar_point_id],
             name: :dialogue_grammar_dependencies_dialogue_id_grammar_point_id
           )

    create index(:dialogue_grammar_dependencies, [:grammar_point_id])
  end
end
