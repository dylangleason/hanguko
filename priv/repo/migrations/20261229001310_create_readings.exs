defmodule Hanguko.Repo.Migrations.CreateReadings do
  use Ecto.Migration

  def change do
    create table(:readings) do
      add :deck_id, references(:decks, on_delete: :restrict), null: false
      add :slug, :text, null: false
      add :title, :text, null: false
      add :title_ko, :text
      add :paragraphs, :map, null: false, default: fragment("'[]'::jsonb")
      add :level, :integer, null: false, default: 1
      add :position, :integer, null: false, default: 0
      add :retired, :boolean, null: false, default: false

      timestamps(type: :utc_datetime)
    end

    create unique_index(:readings, [:slug])
    create index(:readings, [:deck_id, :position])
    create index(:readings, [:level, :position])
  end
end
