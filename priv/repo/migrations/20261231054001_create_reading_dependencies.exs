defmodule Hanguko.Repo.Migrations.CreateReadingDependencies do
  use Ecto.Migration

  # What a reading requires before it unlocks: vocabulary items and grammar
  # points, one junction table each. The foreign keys restrict, so curriculum
  # a reading depends on can never be deleted out from under it.
  def change do
    create table(:reading_item_dependencies) do
      add :reading_id, references(:readings, on_delete: :restrict), null: false
      add :item_id, references(:items, on_delete: :restrict), null: false

      timestamps(type: :utc_datetime)
    end

    create unique_index(:reading_item_dependencies, [:reading_id, :item_id],
             name: :reading_item_dependencies_reading_id_item_id
           )

    create index(:reading_item_dependencies, [:item_id])

    create table(:reading_grammar_dependencies) do
      add :reading_id, references(:readings, on_delete: :restrict), null: false
      add :grammar_point_id, references(:grammar_points, on_delete: :restrict), null: false

      timestamps(type: :utc_datetime)
    end

    create unique_index(:reading_grammar_dependencies, [:reading_id, :grammar_point_id],
             name: :reading_grammar_dependencies_reading_id_grammar_point_id
           )

    create index(:reading_grammar_dependencies, [:grammar_point_id])
  end
end
