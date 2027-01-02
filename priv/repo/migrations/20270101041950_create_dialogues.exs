defmodule Hanguko.Repo.Migrations.CreateDialogues do
  use Ecto.Migration

  def change do
    create table(:dialogues) do
      add :deck_id, references(:decks, on_delete: :restrict), null: false
      add :slug, :text, null: false
      add :title, :text, null: false
      add :title_ko, :text
      # Ordered conversational lines: each a map with a `speaker` key naming
      # one of the dialogue's speakers, `korean` text, and an optional
      # `translation`.
      add :lines, :map, null: false, default: fragment("'[]'::jsonb")
      # The Voice Mapping: each speaker's display `name` and the text-to-speech
      # `voice` their lines are spoken with.
      add :speakers, :map, null: false, default: fragment("'{}'::jsonb")
      add :level, :integer, null: false, default: 1
      add :position, :integer, null: false, default: 0
      add :retired, :boolean, null: false, default: false

      timestamps(type: :utc_datetime)
    end

    create unique_index(:dialogues, [:slug])
    create index(:dialogues, [:deck_id, :position])
    create index(:dialogues, [:level, :position])
  end
end
