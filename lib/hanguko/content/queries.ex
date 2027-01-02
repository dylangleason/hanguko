defmodule Hanguko.Content.Queries do
  @moduledoc """
  Queries over the curriculum, used by `Hanguko.Content`, its importer, and
  the study queue.

  Functions here build `Ecto.Query` structs and never touch the database; the
  caller decides what to run, and inside which transaction. Queries name
  their bindings (`:deck`, `:item`, `:grammar_point`, `:reading`,
  `:dialogue`) so the narrowing functions can be chained onto any query that
  has the binding they need.
  """
  import Ecto.Query, warn: false

  alias Hanguko.Content.{
    Deck,
    Dialogue,
    DialogueGrammarDependency,
    DialogueItemDependency,
    GrammarPoint,
    GrammarProgress,
    Item,
    Reading,
    ReadingGrammarDependency,
    ReadingItemDependency
  }

  ## Decks

  @doc "Decks that haven't been retired."
  def active_decks, do: from(d in Deck, as: :deck, where: not d.retired)

  @doc "Active decks, each with `item_count` set to its number of active items."
  def active_decks_with_item_counts do
    item_counts =
      from i in Item,
        where: not i.retired,
        group_by: i.deck_id,
        select: %{deck_id: i.deck_id, count: count(i.id)}

    from [deck: d] in active_decks(),
      left_join: c in subquery(item_counts),
      on: c.deck_id == d.id,
      select_merge: %{item_count: coalesce(c.count, 0)}
  end

  @doc """
  Narrows a deck query to one id, or to any id in a list or set. `nil` keeps
  every id.
  """
  def of_id(query, nil), do: query
  def of_id(query, %MapSet{} = ids), do: where(query, [deck: d], d.id in ^MapSet.to_list(ids))
  def of_id(query, ids) when is_list(ids), do: where(query, [deck: d], d.id in ^ids)
  def of_id(query, id), do: where(query, [deck: d], d.id == ^id)

  @doc """
  Narrows a deck query to one kind, or to any kind in a list. `nil` keeps
  every kind.
  """
  def of_kind(query, nil), do: query
  def of_kind(query, kinds) when is_list(kinds), do: where(query, [deck: d], d.kind in ^kinds)
  def of_kind(query, kind), do: where(query, [deck: d], d.kind == ^kind)

  @doc """
  Orders a query with a `:deck` binding the way the curriculum is taught: by
  kind, in the order of `Deck.kinds/0`, then level and position.
  """
  def in_curriculum_order(query) do
    kinds = Enum.map(Deck.kinds(), &Atom.to_string/1)

    order_by(query, [deck: d], [
      fragment("array_position(?::text[], ?::text)", ^kinds, d.kind),
      d.level,
      d.position,
      d.id
    ])
  end

  @doc "Narrows a query with a `:deck` binding to the deck with `id`."
  def deck_by_id(query, id), do: where(query, [deck: d], d.id == ^id)

  @doc "Narrows a query with a `:deck` binding to the deck with `slug`."
  def deck_by_slug(query, slug), do: where(query, [deck: d], d.slug == ^slug)

  @doc "Preloads each deck's active items, in position order."
  def with_active_items(query), do: preload(query, items: ^active_items())

  ## Items

  @doc "Items that haven't been retired, in position order."
  def active_items do
    from i in Item, as: :item, where: not i.retired, order_by: [i.position, i.id]
  end

  @doc """
  Narrows a query with an `:item` binding to what `user_id` may study: items
  that belong to no grammar point, and example sentences whose grammar point
  the user has marked as learned.
  """
  def unlocked_for(query, user_id) do
    query
    |> join(:left, [item: i], p in GrammarProgress,
      as: :unlocked_by,
      on: p.grammar_point_id == i.grammar_point_id and p.user_id == ^user_id
    )
    |> where([item: i, unlocked_by: p], is_nil(i.grammar_point_id) or not is_nil(p.id))
  end

  ## Grammar

  @doc """
  Grammar points that haven't been retired. Given a user id, each has
  `learned_at` set from that user's progress (`nil` when not learned).
  """
  def active_grammar_points(user_id \\ nil)

  def active_grammar_points(nil) do
    from g in GrammarPoint, as: :grammar_point, where: not g.retired
  end

  def active_grammar_points(user_id) do
    from [grammar_point: g] in active_grammar_points(nil),
      left_join: p in GrammarProgress,
      on: p.grammar_point_id == g.id and p.user_id == ^user_id,
      select_merge: %{learned_at: p.learned_at}
  end

  @doc "Narrows a query with a `:grammar_point` binding to the point with `slug`."
  def grammar_point_by_slug(query, slug),
    do: where(query, [grammar_point: g], g.slug == ^slug)

  @doc """
  Orders grammar points as lessons: by level, then their deck's position,
  then their own.
  """
  def in_lesson_order(query) do
    query
    |> join(:left, [grammar_point: g], d in assoc(g, :deck), as: :deck)
    |> order_by([grammar_point: g, deck: d], [g.level, d.position, g.position, g.id])
  end

  @doc "Preloads a grammar point's deck and its active example sentences, in order."
  def with_deck_and_examples(query), do: preload(query, [:deck, items: ^active_items()])

  @doc "The ids of the grammar points `user_id` has marked as learned."
  def learned_grammar_point_ids(user_id) do
    from p in GrammarProgress, where: p.user_id == ^user_id, select: p.grammar_point_id
  end

  @doc "`user_id`'s progress on one grammar point: at most one row."
  def grammar_progress(user_id, grammar_point_id) do
    from p in GrammarProgress,
      where: p.user_id == ^user_id and p.grammar_point_id == ^grammar_point_id
  end

  ## Readings

  @doc "Readings that haven't been retired, in position order."
  def active_readings do
    from r in Reading, as: :reading, where: not r.retired, order_by: [r.position, r.id]
  end

  @doc "Narrows a query with a `:reading` binding to readings belonging to `deck_id`."
  def readings_for_deck(query, deck_id) do
    where(query, [reading: r], r.deck_id == ^deck_id)
  end

  @doc "Narrows a query with a `:reading` binding to the reading with `slug`."
  def reading_by_slug(query, slug) do
    where(query, [reading: r], r.slug == ^slug)
  end

  @doc "Preloads a reading's or a dialogue's deck."
  def with_deck(query) do
    preload(query, [:deck])
  end

  ## Dialogues

  @doc "Dialogues that haven't been retired, in position order."
  def active_dialogues do
    from d in Dialogue, as: :dialogue, where: not d.retired, order_by: [d.position, d.id]
  end

  @doc "Narrows a query with a `:dialogue` binding to dialogues belonging to `deck_id`."
  def dialogues_for_deck(query, deck_id) do
    where(query, [dialogue: d], d.deck_id == ^deck_id)
  end

  @doc "Narrows a query with a `:dialogue` binding to the dialogue with `slug`."
  def dialogue_by_slug(query, slug) do
    where(query, [dialogue: d], d.slug == ^slug)
  end

  ## Importing

  @doc "All decks (including retired), for diffing against incoming content packs."
  def all_decks, do: from(d in Deck, as: :deck)

  @doc "All items (including retired), for diffing against incoming content packs."
  def all_items, do: from(i in Item, as: :item)

  @doc "All grammar points (including retired), for diffing against incoming content packs."
  def all_grammar_points, do: from(g in GrammarPoint, as: :grammar_point)

  @doc """
  Active decks whose slug isn't among `slugs`: those that have left the
  packs, which the importer retires.
  """
  def missing_decks(slugs), do: from(d in Deck, where: d.slug not in ^slugs and not d.retired)

  @doc "Active items whose source key isn't among `source_keys`."
  def missing_items(source_keys) do
    from i in Item, where: i.source_key not in ^source_keys and not i.retired
  end

  @doc "Active grammar points whose slug isn't among `slugs`."
  def missing_grammar_points(slugs) do
    from g in GrammarPoint, where: g.slug not in ^slugs and not g.retired
  end

  @doc "All readings (including retired), for diffing against incoming content packs."
  def all_readings, do: from(r in Reading, as: :reading)

  @doc "Active readings whose slug isn't among `slugs`."
  def missing_readings(slugs) do
    from r in Reading, where: r.slug not in ^slugs and not r.retired
  end

  @doc """
  Dependency junction rows of readings that have left the packs. The importer
  removes them with the readings they gated: a retired reading gates nothing,
  and a reading that returns declares its dependencies again.
  """
  def retired_reading_item_dependencies do
    from d in ReadingItemDependency,
      join: r in assoc(d, :reading),
      as: :reading,
      where: r.retired
  end

  @doc "As `retired_reading_item_dependencies/0`, for grammar dependencies."
  def retired_reading_grammar_dependencies do
    from d in ReadingGrammarDependency,
      join: r in assoc(d, :reading),
      as: :reading,
      where: r.retired
  end

  @doc """
  The item ids of a reading's current vocabulary dependency rows, which the
  importer diffs the pack's declared dependencies against when syncing them.
  """
  def reading_item_dependency_ids(reading_id) do
    from d in ReadingItemDependency,
      as: :reading_item_dependency,
      where: d.reading_id == ^reading_id,
      select: d.item_id
  end

  @doc """
  The vocabulary dependency junction rows of `reading_id` naming items among
  `item_ids` — the rows the importer removes when a pack stops declaring them.
  """
  def stale_reading_item_dependencies(reading_id, item_ids) do
    from d in ReadingItemDependency,
      as: :reading_item_dependency,
      where: d.reading_id == ^reading_id and d.item_id in ^item_ids
  end

  @doc "The grammar point ids of a reading's current grammar dependency rows."
  def reading_grammar_dependency_ids(reading_id) do
    from d in ReadingGrammarDependency,
      as: :reading_grammar_dependency,
      where: d.reading_id == ^reading_id,
      select: d.grammar_point_id
  end

  @doc "As `stale_reading_item_dependencies/2`, for grammar dependencies."
  def stale_reading_grammar_dependencies(reading_id, grammar_point_ids) do
    from d in ReadingGrammarDependency,
      as: :reading_grammar_dependency,
      where: d.reading_id == ^reading_id and d.grammar_point_id in ^grammar_point_ids
  end

  @doc "All dialogues (including retired), for diffing against incoming content packs."
  def all_dialogues, do: from(d in Dialogue, as: :dialogue)

  @doc "Active dialogues whose slug isn't among `slugs`."
  def missing_dialogues(slugs) do
    from d in Dialogue, where: d.slug not in ^slugs and not d.retired
  end

  @doc """
  Dependency junction rows of dialogues that have left the packs. The importer
  removes them with the dialogues they gated: a retired dialogue gates nothing,
  and a dialogue that returns declares its dependencies again.
  """
  def retired_dialogue_item_dependencies do
    from d in DialogueItemDependency,
      join: dlg in assoc(d, :dialogue),
      as: :dialogue,
      where: dlg.retired
  end

  @doc "As `retired_dialogue_item_dependencies/0`, for grammar dependencies."
  def retired_dialogue_grammar_dependencies do
    from d in DialogueGrammarDependency,
      join: dlg in assoc(d, :dialogue),
      as: :dialogue,
      where: dlg.retired
  end

  @doc """
  The item ids of a dialogue's current vocabulary dependency rows, which the
  importer diffs the pack's declared dependencies against when syncing them.
  """
  def dialogue_item_dependency_ids(dialogue_id) do
    from d in DialogueItemDependency,
      as: :dialogue_item_dependency,
      where: d.dialogue_id == ^dialogue_id,
      select: d.item_id
  end

  @doc """
  The vocabulary dependency junction rows of `dialogue_id` naming items among
  `item_ids` — the rows the importer removes when a pack stops declaring them.
  """
  def stale_dialogue_item_dependencies(dialogue_id, item_ids) do
    from d in DialogueItemDependency,
      as: :dialogue_item_dependency,
      where: d.dialogue_id == ^dialogue_id and d.item_id in ^item_ids
  end

  @doc "The grammar point ids of a dialogue's current grammar dependency rows."
  def dialogue_grammar_dependency_ids(dialogue_id) do
    from d in DialogueGrammarDependency,
      as: :dialogue_grammar_dependency,
      where: d.dialogue_id == ^dialogue_id,
      select: d.grammar_point_id
  end

  @doc "As `stale_dialogue_item_dependencies/2`, for grammar dependencies."
  def stale_dialogue_grammar_dependencies(dialogue_id, grammar_point_ids) do
    from d in DialogueGrammarDependency,
      as: :dialogue_grammar_dependency,
      where: d.dialogue_id == ^dialogue_id and d.grammar_point_id in ^grammar_point_ids
  end
end
