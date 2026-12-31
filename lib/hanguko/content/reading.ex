defmodule Hanguko.Content.Reading do
  @moduledoc """
  A reading designed for reading comprehension, consisting of paragraphs
  and belonging to a `Deck`.

  Like decks and grammar points, readings are global curriculum loaded from
  `priv/content` by `Hanguko.Content.Importer`; the slug is their stable identity.

  `paragraphs` is a list of maps, each containing `"korean"` text and an optional
  `"translation"`.

  What a reading requires before it unlocks — vocabulary items and grammar
  points — is not a column here: the importer stores it as rows in
  `Hanguko.Content.ReadingItemDependency` and
  `Hanguko.Content.ReadingGrammarDependency`, synced from the pack's
  `dependencies:`. Whether those dependencies are met for a learner is
  `Hanguko.Progress`'s call.
  """
  use Ecto.Schema
  import Ecto.Changeset

  schema "readings" do
    field :slug, :string
    field :title, :string
    field :title_ko, :string
    field :paragraphs, {:array, :map}, default: []
    field :level, :integer, default: 1
    field :position, :integer, default: 0
    field :retired, :boolean, default: false

    belongs_to :deck, Hanguko.Content.Deck

    timestamps(type: :utc_datetime)
  end

  @doc false
  def import_changeset(reading, attrs) do
    reading
    |> cast(attrs, [
      :slug,
      :title,
      :title_ko,
      :paragraphs,
      :level,
      :position,
      :retired
    ])
    |> validate_required([:slug, :title])
    |> validate_format(:slug, ~r/^[a-z0-9]+(-[a-z0-9]+)*$/,
      message: "must be lowercase words separated by dashes"
    )
    |> validate_number(:level, greater_than: 0)
    |> validate_paragraphs()
    |> unique_constraint(:slug)
  end

  defp validate_paragraphs(changeset) do
    paragraphs = get_field(changeset, :paragraphs)

    cond do
      is_nil(paragraphs) or paragraphs == [] ->
        add_error(changeset, :paragraphs, "can't be blank")

      not Enum.all?(paragraphs, &valid_paragraph?/1) ->
        add_error(
          changeset,
          :paragraphs,
          "each paragraph must be a map with a non-empty `korean` text"
        )

      true ->
        changeset
    end
  end

  defp valid_paragraph?(%{"korean" => korean}) when is_binary(korean),
    do: String.trim(korean) != ""

  defp valid_paragraph?(_), do: false
end
