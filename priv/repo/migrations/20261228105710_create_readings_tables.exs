defmodule Hanguko.Repo.Migrations.CreateReadingsTables do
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

    create table(:reading_completions) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :reading_id, references(:readings, on_delete: :restrict), null: false
      add :completed_at, :utc_datetime, null: false

      timestamps(type: :utc_datetime)
    end

    create unique_index(:reading_completions, [:user_id, :reading_id])
    create index(:reading_completions, [:reading_id])
  end
end
