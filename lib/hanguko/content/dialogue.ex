defmodule Hanguko.Content.Dialogue do
  @moduledoc """
  A dialogue designed for reading and listening comprehension: a sequenced
  conversation between multiple speakers, belonging to a `Deck`.

  Like decks and grammar points, dialogues are global curriculum loaded from
  `priv/content` by `Hanguko.Content.Importer`; the slug is their stable
  identity.

  `lines` is an ordered list of maps, each with a `"speaker"` key naming one
  of the dialogue's speakers, `"korean"` text, and an optional
  `"translation"`. `speakers` is the Voice Mapping (see GLOSSARY.md): a map
  of speaker id to `%{"name" => display name, "voice" => text-to-speech
  voice}`, so every line is spoken by the persona its speaker speaks with.
  Every line's speaker must be declared in `speakers`.

  What a dialogue requires before it unlocks — vocabulary items and grammar
  points — is not a column here: the importer stores it as rows in
  `Hanguko.Content.DialogueItemDependency` and
  `Hanguko.Content.DialogueGrammarDependency`, synced from the pack's
  `dependencies:`. Whether those dependencies are met for a learner is
  `Hanguko.Progress`'s call.
  """
  use Ecto.Schema
  import Ecto.Changeset

  schema "dialogues" do
    field :slug, :string
    field :title, :string
    field :title_ko, :string
    field :lines, {:array, :map}, default: []
    field :speakers, :map, default: %{}
    field :level, :integer, default: 1
    field :position, :integer, default: 0
    field :retired, :boolean, default: false

    belongs_to :deck, Hanguko.Content.Deck

    timestamps(type: :utc_datetime)
  end

  @doc false
  def import_changeset(dialogue, attrs) do
    dialogue
    |> cast(attrs, [
      :slug,
      :title,
      :title_ko,
      :lines,
      :speakers,
      :level,
      :position,
      :retired
    ])
    |> validate_required([:slug, :title, :lines, :speakers])
    |> validate_format(:slug, ~r/^[a-z0-9]+(-[a-z0-9]+)*$/,
      message: "must be lowercase words separated by dashes"
    )
    |> validate_number(:level, greater_than: 0)
    |> validate_lines()
    |> validate_speakers()
    |> validate_declared_speakers()
    |> unique_constraint(:slug)
  end

  defp validate_lines(changeset) do
    lines = get_field(changeset, :lines)

    cond do
      is_nil(lines) or lines == [] ->
        add_error(changeset, :lines, "can't be blank")

      not Enum.all?(lines, &valid_line?/1) ->
        add_error(
          changeset,
          :lines,
          "each line must be a map with non-empty `speaker` and `korean` text"
        )

      true ->
        changeset
    end
  end

  defp valid_line?(%{"speaker" => speaker, "korean" => korean})
       when is_binary(speaker) and is_binary(korean),
       do: String.trim(speaker) != "" and String.trim(korean) != ""

  defp valid_line?(_), do: false

  defp validate_speakers(changeset) do
    speakers = get_field(changeset, :speakers)

    cond do
      not is_map(speakers) or speakers == %{} ->
        add_error(changeset, :speakers, "can't be blank")

      not Enum.all?(speakers, fn {id, speaker} -> valid_speaker?(id, speaker) end) ->
        add_error(
          changeset,
          :speakers,
          "each speaker must be a map with non-empty `name` and `voice`"
        )

      true ->
        changeset
    end
  end

  defp valid_speaker?(id, %{"name" => name, "voice" => voice})
       when is_binary(id) and is_binary(name) and is_binary(voice),
       do: String.trim(id) != "" and String.trim(name) != "" and String.trim(voice) != ""

  defp valid_speaker?(_id, _speaker), do: false

  # A line may only be spoken by a speaker the dialogue declares, so the
  # Voice Mapping covers every line and audio generation always has a voice
  # to speak it with.
  defp validate_declared_speakers(changeset) do
    case {get_field(changeset, :lines), get_field(changeset, :speakers)} do
      {lines, speakers} when is_list(lines) and is_map(speakers) ->
        Enum.reduce(lines, changeset, fn
          %{"speaker" => speaker}, cs when is_binary(speaker) ->
            if Map.has_key?(speakers, speaker) do
              cs
            else
              add_error(cs, :lines, "speaker #{inspect(speaker)} is not declared in speakers")
            end

          _line, cs ->
            cs
        end)

      _other ->
        changeset
    end
  end
end
