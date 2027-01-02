defmodule Hanguko.Progress.Queries do
  @moduledoc """
  The queries behind `Hanguko.Progress`: aggregate history built on
  `Hanguko.SRS.Queries`, reading and dialogue completions, and the unlock state
  of readings and dialogues built on their dependency junctions.

  Days are study days, grouped in the database with
  `Hanguko.SRS.Day.study_day/3`. `day` is a `{timezone, rollover_hour}`
  tuple. Queries name their bindings (`:reading_completion`,
  `:dialogue_completion`, `:dependency`, `:item`, `:grammar_point`,
  `:material`, `:deck`) so narrowing functions can chain onto any query that
  has the binding they need.
  """
  import Ecto.Query, warn: false
  import Hanguko.SRS.Day, only: [study_day: 3]

  alias Hanguko.Content.{
    Dialogue,
    DialogueGrammarDependency,
    DialogueItemDependency,
    GrammarProgress,
    Reading,
    ReadingGrammarDependency,
    ReadingItemDependency
  }

  alias Hanguko.Content.Queries, as: ContentQueries
  alias Hanguko.Progress.{DialogueCompletion, ReadingCompletion}
  alias Hanguko.SRS.Card
  alias Hanguko.SRS.Queries, as: SRSQueries

  # The Learned State for vocabulary: a card of the item in `review` or
  # `relearning`. Cards still in the initial `learning` steps haven't got
  # there yet. See the Learned State in GLOSSARY.md.
  @learned_states [:review, :relearning]

  @doc """
  `%{date: date, reviews: count, duration_ms: total}` for each study day on
  which `user_id` reviewed anything.
  """
  def reviews_by_study_day(user_id, {timezone, hour}) do
    from [log: l] in SRSQueries.review_logs(user_id),
      group_by: selected_as(:date),
      select: %{
        date: selected_as(study_day(l.reviewed_at, ^timezone, ^hour), :date),
        reviews: count(l.id),
        duration_ms: coalesce(sum(l.duration_ms), 0)
      }
  end

  @doc """
  `{reviews, remembered}` for `user_id`'s reviews of cards already in review,
  from the study day `first` on: how many there were, and how many weren't
  rated Again.
  """
  def retention_since(user_id, {timezone, hour}, %Date{} = first) do
    from [log: l] in SRSQueries.of_review_cards(SRSQueries.review_logs(user_id)),
      where: study_day(l.reviewed_at, ^timezone, ^hour) >= type(^first, :date),
      select: {count(l.id), filter(count(l.id), l.rating > 1)}
  end

  @doc """
  `%{date: date, cards: count}` for each study day from `today` to `last` on
  which studied cards (see `Hanguko.SRS.Queries.studied_cards/2`) come due.
  Overdue cards count towards `today`.
  """
  def due_by_study_day(user_id, deck_ids, {timezone, hour}, %Date{} = today, %Date{} = last) do
    from [card: c] in SRSQueries.studied_cards(user_id, deck_ids),
      where: study_day(c.due, ^timezone, ^hour) <= type(^last, :date),
      group_by: selected_as(:date),
      select: %{
        date:
          selected_as(
            fragment("GREATEST(?, ?)", study_day(c.due, ^timezone, ^hour), type(^today, :date)),
            :date
          ),
        cards: count(c.id)
      }
  end

  @doc """
  `%{learning: count, relearning: count, young: count, mature: count,
  suspended: count, total: count}` for `user_id`'s cards of active items,
  whether or not their deck is still enrolled.

  Suspended cards are counted only under `:suspended`. A review card counts
  as `:mature` once `stability` reaches `mature_stability_days`; a missing
  stability counts as 0, so it's `:young`.
  """
  def card_counts(user_id, mature_stability_days) do
    from [card: c] in SRSQueries.active_cards(user_id),
      select: %{
        learning: filter(count(c.id), not c.suspended and c.state == :learning),
        relearning: filter(count(c.id), not c.suspended and c.state == :relearning),
        young:
          filter(
            count(c.id),
            not c.suspended and c.state == :review and
              coalesce(c.stability, 0) < ^mature_stability_days
          ),
        mature:
          filter(
            count(c.id),
            not c.suspended and c.state == :review and
              coalesce(c.stability, 0) >= ^mature_stability_days
          ),
        suspended: filter(count(c.id), c.suspended),
        total: count(c.id)
      }
  end

  ## Completions

  @doc """
  Returns a query for `user_id`'s completion of the reading with `reading_id`,
  if any.
  """
  def reading_completion(user_id, reading_id) do
    from rc in ReadingCompletion,
      as: :reading_completion,
      where: rc.user_id == ^user_id and rc.reading_id == ^reading_id
  end

  @doc """
  Returns a query selecting the reading IDs of `user_id`'s completed readings.
  """
  def completed_reading_ids(user_id) do
    from rc in ReadingCompletion,
      as: :reading_completion,
      where: rc.user_id == ^user_id,
      select: rc.reading_id
  end

  @doc """
  Returns a query for `user_id`'s completion of the dialogue with
  `dialogue_id`, if any.
  """
  def dialogue_completion(user_id, dialogue_id) do
    from dc in DialogueCompletion,
      as: :dialogue_completion,
      where: dc.user_id == ^user_id and dc.dialogue_id == ^dialogue_id
  end

  @doc """
  Returns a query selecting the dialogue IDs of `user_id`'s completed
  dialogues.
  """
  def completed_dialogue_ids(user_id) do
    from dc in DialogueCompletion,
      as: :dialogue_completion,
      where: dc.user_id == ^user_id,
      select: dc.dialogue_id
  end

  ## Unlocks

  # The Learned State rule lives in these joins and nowhere else: a
  # dependency is unmet while its item has no card of the user's in
  # `review` or `relearning` state, or its grammar point has no
  # `grammar_progress` row. A `nil` user id is an anonymous visitor, who has
  # learned nothing, so every dependency is unmet and the learned-state
  # joins drop away. Readings and dialogues declare their dependencies the
  # same way, so the rule is built once per kind and over whichever junction
  # schema it is given.
  defp learned_item_state(query, nil), do: query

  defp learned_item_state(query, user_id) do
    from [item: i] in query,
      left_join: c in Card,
      on: c.item_id == i.id and c.user_id == ^user_id and c.state in ^@learned_states,
      where: is_nil(c.id)
  end

  defp learned_grammar_state(query, nil), do: query

  defp learned_grammar_state(query, user_id) do
    from [grammar_point: p] in query,
      left_join: gp in GrammarProgress,
      on: gp.grammar_point_id == p.id and gp.user_id == ^user_id,
      where: is_nil(gp.id)
  end

  # Ecto's `from` takes its schema literally, so each junction table and the
  # two material tables are named once each here; everything the readings' and
  # dialogues' sides share about them - the learned-state joins above, the
  # ready-list shape below - is built once.
  defp item_dependency_query(ReadingItemDependency) do
    from d in ReadingItemDependency,
      as: :dependency,
      join: i in assoc(d, :item),
      as: :item
  end

  defp item_dependency_query(DialogueItemDependency) do
    from d in DialogueItemDependency,
      as: :dependency,
      join: i in assoc(d, :item),
      as: :item
  end

  defp grammar_dependency_query(ReadingGrammarDependency) do
    from g in ReadingGrammarDependency,
      as: :dependency,
      join: p in assoc(g, :grammar_point),
      as: :grammar_point
  end

  defp grammar_dependency_query(DialogueGrammarDependency) do
    from g in DialogueGrammarDependency,
      as: :dependency,
      join: p in assoc(g, :grammar_point),
      as: :grammar_point
  end

  defp material_query(Reading) do
    from m in Reading,
      as: :material,
      join: d in assoc(m, :deck),
      as: :deck,
      where: not m.retired and not d.retired,
      preload: [:deck]
  end

  defp material_query(Dialogue) do
    from m in Dialogue,
      as: :material,
      join: d in assoc(m, :deck),
      as: :deck,
      where: not m.retired and not d.retired,
      preload: [:deck]
  end

  defp unmet_item_dependency_rows(schema, user_id) do
    learned_item_state(item_dependency_query(schema), user_id)
  end

  defp unmet_grammar_dependency_rows(schema, user_id) do
    learned_grammar_state(grammar_dependency_query(schema), user_id)
  end

  @doc """
  `{reading_id, %Item{}}` pairs for the vocabulary dependencies of the
  readings with ids in `reading_ids` that `user_id` has not reached the
  Learned State for: the item has no card of theirs in `review` or
  `relearning` state.

  A `nil` user id is an anonymous visitor, who has learned nothing, so every
  dependency is unmet.
  """
  def unmet_item_dependencies(user_id, reading_ids) do
    from [dependency: d, item: i] in unmet_item_dependency_rows(ReadingItemDependency, user_id),
      where: d.reading_id in ^reading_ids,
      select: {d.reading_id, i}
  end

  @doc """
  `{reading_id, %GrammarPoint{}}` pairs for the grammar dependencies of the
  readings with ids in `reading_ids` that `user_id` has not reached the
  Learned State for: no `grammar_progress` row exists for the point.

  A `nil` user id is an anonymous visitor, who has learned nothing, so every
  dependency is unmet.
  """
  def unmet_grammar_dependencies(user_id, reading_ids) do
    from [dependency: g, grammar_point: p] in unmet_grammar_dependency_rows(
           ReadingGrammarDependency,
           user_id
         ),
         where: g.reading_id in ^reading_ids,
         select: {g.reading_id, p}
  end

  @doc """
  `{dialogue_id, %Item{}}` pairs for the vocabulary dependencies of the
  dialogues with ids in `dialogue_ids` that `user_id` has not reached the
  Learned State for: the item has no card of theirs in `review` or
  `relearning` state.

  A `nil` user id is an anonymous visitor, who has learned nothing, so every
  dependency is unmet.
  """
  def unmet_dialogue_item_dependencies(user_id, dialogue_ids) do
    from [dependency: d, item: i] in unmet_item_dependency_rows(DialogueItemDependency, user_id),
      where: d.dialogue_id in ^dialogue_ids,
      select: {d.dialogue_id, i}
  end

  @doc """
  `{dialogue_id, %GrammarPoint{}}` pairs for the grammar dependencies of the
  dialogues with ids in `dialogue_ids` that `user_id` has not reached the
  Learned State for: no `grammar_progress` row exists for the point.

  A `nil` user id is an anonymous visitor, who has learned nothing, so every
  dependency is unmet.
  """
  def unmet_dialogue_grammar_dependencies(user_id, dialogue_ids) do
    from [dependency: g, grammar_point: p] in unmet_grammar_dependency_rows(
           DialogueGrammarDependency,
           user_id
         ),
         where: g.dialogue_id in ^dialogue_ids,
         select: {g.dialogue_id, p}
  end

  # The materials with at least one unmet dependency, as subqueries for
  # `ready_query/5`, over the same joins as the pair queries above. The only
  # thing the two kinds differ in here is the material's own id column, so it
  # is passed in.
  defp unmet_item_dependency_ids(schema, material_id_field, user_id) do
    from [dependency: d] in unmet_item_dependency_rows(schema, user_id),
      select: field(d, ^material_id_field)
  end

  defp unmet_grammar_dependency_ids(schema, material_id_field, user_id) do
    from [dependency: g] in unmet_grammar_dependency_rows(schema, user_id),
      select: field(g, ^material_id_field)
  end

  @doc """
  The readings `user_id` is ready to read: active readings in active decks
  whose dependencies have all reached the Learned State — no unmet item or
  grammar dependency — and that they have not completed. In curriculum
  order, deck by deck, then by the reading's own position, with the deck
  preloaded.

  A `nil` user id is an anonymous visitor: they have completed nothing and
  have learned nothing, so only dependency-free readings are offered.
  """
  def ready_to_read(user_id) do
    ready_query(
      Reading,
      unmet_item_dependency_ids(ReadingItemDependency, :reading_id, user_id),
      unmet_grammar_dependency_ids(ReadingGrammarDependency, :reading_id, user_id),
      user_id && completed_reading_ids(user_id),
      user_id
    )
  end

  @doc """
  The dialogues `user_id` is ready to read: active dialogues in active decks
  whose dependencies have all reached the Learned State — no unmet item or
  grammar dependency — and that they have not completed. In curriculum
  order, deck by deck, then by the dialogue's own position, with the deck
  preloaded.

  A `nil` user id is an anonymous visitor: they have completed nothing and
  have learned nothing, so only dependency-free dialogues are offered.
  """
  def ready_to_read_dialogues(user_id) do
    ready_query(
      Dialogue,
      unmet_item_dependency_ids(DialogueItemDependency, :dialogue_id, user_id),
      unmet_grammar_dependency_ids(DialogueGrammarDependency, :dialogue_id, user_id),
      user_id && completed_dialogue_ids(user_id),
      user_id
    )
  end

  # The shape both ready lists share: active material in active decks with no
  # unmet dependency, minus what the user has already completed, in
  # curriculum order. `completed_ids` is nil for an anonymous visitor, who
  # has completed nothing.
  defp ready_query(schema, unmet_items, unmet_grammar, completed_ids, user_id) do
    base =
      material_query(schema)
      |> where([material: m], m.id not in subquery(unmet_items))
      |> where([material: m], m.id not in subquery(unmet_grammar))

    base =
      if user_id do
        where(base, [material: m], m.id not in subquery(completed_ids))
      else
        base
      end

    base
    |> ContentQueries.in_curriculum_order()
    |> order_by([material: m, deck: d], [m.level, m.position, m.id])
  end
end
