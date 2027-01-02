defmodule Hanguko.Audio.Batch do
  @moduledoc """
  Pre-renders many clips at once, for `mix hanguko.audio.generate` and
  `Hanguko.Release.generate_audio/0`.

  The work lives here rather than in the Mix task because a release has no
  Mix: both entry points call these functions and print the result themselves,
  so the loop that spends money exists once.

  Entries are passed in rather than read from `Hanguko.Content`, which keeps
  the audio subsystem unaware of the curriculum. Deciding what is worth
  pronouncing is the caller's business; this module only knows how to buy it in
  bulk without buying anything twice.

  An entry is a text or a `{text, opts}` pair, where `opts` is a keyword list
  of `Hanguko.Audio` options for that entry's clip — in practice a dialogue
  speaker's `:voice`, so one batch can pre-render a dialogue with every line
  in the voice its speaker speaks with. An entry's options are merged over the
  options passed to the batch itself, and the merge is honored everywhere an
  entry's clip is worked out: synthesis, de-duplication, and the check for
  which entries are missing. Two entries are one clip when their texts
  canonicalize alike under the same options: the same text under another voice
  is another clip.

  Nothing here raises on a failed clip. One text that the provider refuses
  shouldn't abandon the other two hundred, so failures are collected and
  returned for the caller to report.
  """

  alias Hanguko.Audio

  @max_concurrency 4

  @doc """
  Returns what `generate/2` would synthesize for `entries`, as
  `%{texts: [text], characters: n, entries: [{text, opts}]}`.

  This is what `--dry-run` prints and what a real run prints before it starts,
  so the decision to spend is made against a number rather than a hope. The
  texts are those with no clip yet, found in one query per distinct set of
  entry options with `Hanguko.Audio.urls_for/2`; `characters` counts them the
  way the provider bills and the monthly budget sums, over the canonical form.
  De-duplication goes by the clip key - the canonical form under the options
  that key the clip - so two spellings differing only in spacing or Unicode
  normalization are one text here: one clip serves both, and counting them
  separately would overstate the spend and buy the clip twice.

  `:entries` are the missing entries themselves, `{text, opts}` pairs whose
  options key their clip, so a caller can hand them straight back to
  `generate/2` as `:missing` without re-deriving them - a voice-mapped entry
  stays matched to its own voice's clip on the way back in.

  Returns `%{texts: [], characters: 0, entries: []}` when audio is disabled,
  since no text can be matched to a clip without a provider to key it by. A
  caller that wants to tell "nothing to do" from "switched off" checks the
  provider itself.

  Takes the same `:provider`, `:voice` and `:storage` options as
  `Hanguko.Audio.clip_key/2`.
  """
  def pending(entries, opts \\ []) do
    if Audio.enabled?(opts) do
      missing = entries |> normalize() |> dedupe(opts) |> missing_entries(opts)
      texts = texts_of(missing)

      %{texts: texts, characters: characters(texts), entries: missing}
    else
      %{texts: [], characters: 0, entries: []}
    end
  end

  @doc """
  Synthesizes and stores a clip for each of `entries` that hasn't got one,
  returning `%{generated: n, skipped: n, failed: [{text, reason}]}`.

  Every clip is recorded with `source: :batch`, which keeps pre-rendering the
  curriculum out of the monthly on-demand budget: it is one deliberate spend by
  whoever runs the task, not something to ration per request. No rate limiter
  is involved for the same reason.

  Pass everything worth pronouncing; the misses are worked out here with
  `pending/2`, unless passed precomputed via `:missing`. That is what makes
  the two counts mean what they say - `generated` is clips bought, `skipped`
  is texts that already had one - and it is why a second run reports
  `generated: 0` rather than counting cache hits as work.

  Runs #{@max_concurrency} texts at a time by default. The provider is a
  network call with retries, so some concurrency matters; too much invites the
  429s that `Hanguko.Audio.Providers.Google` would then have to sit out. Each
  clip waits as long as it needs, since the retries have their own bounds.

  Options: those of `Hanguko.Audio.ensure_clip/2`, plus

    * `:max_concurrency` - how many texts to synthesize at once
    * `:missing` - precomputed list of missing entries from `pending/2`'s
      `:entries`, skipping the check for already-stored clips. Entries passed
      here are matched by clip key, so a `{text, opts}` pair only matches an
      entry whose options key the same clip
  """
  def generate(entries, opts \\ []) do
    if Audio.enabled?(opts) do
      {entries, missing, opts} = resolve_missing(entries, opts)
      opts = Keyword.put(opts, :source, :batch)

      {generated, failed} =
        tally(missing, opts, fn {text, entry_opts} ->
          {text, Audio.ensure_clip(text, Keyword.merge(opts, entry_opts))}
        end)

      %{generated: generated, skipped: length(entries) - length(missing), failed: failed}
    else
      texts =
        entries
        |> normalize()
        # One entry per text and options: the same rule the enabled branch
        # keys clips by, with the voice included, so a text under two voices
        # is reported as the two clips it is.
        |> Enum.uniq_by(fn {text, entry_opts} -> {Audio.canonical(text), entry_opts} end)

      %{generated: 0, skipped: 0, failed: Enum.map(texts, &{elem(&1, 0), :disabled})}
    end
  end

  @doc """
  Runs `pending/2` and `generate/2` for `entries`, returning
  `%{missing: [text], characters: n, generated: n, skipped: n, failed: [{text, reason}]}`.

  This is what `mix hanguko.audio.generate` and
  `Hanguko.Release.generate_audio/0` call to do their work in one step. The
  sequence is always the same: find what is missing, count the characters to be
  spent, notify `:on_pending` if provided, and synthesize the missing clips.

  Options: those of `generate/2`, plus

    * `:on_pending` - an optional 1-arity function called with
      `%{texts: missing, characters: characters}` before synthesis begins
  """
  def run(entries, opts \\ []) do
    {missing, characters, opts} = missing_and_characters(entries, opts)

    if on_pending = opts[:on_pending] do
      on_pending.(%{texts: texts_of(missing), characters: characters})
    end

    results = generate(entries, Keyword.put(opts, :missing, missing))

    Map.merge(results, %{missing: texts_of(missing), characters: characters})
  end

  @doc """
  Re-synthesizes every clip whose audio has gone missing from storage,
  returning `%{repaired: n, failed: [{text, reason}]}`.

  This is what `--verify` does. `Hanguko.Audio.ensure_clip/2` will never notice
  such a clip - a row is its record that the text has been paid for - so
  without this pass a clip whose file vanished serves a permanent 404 and no
  amount of regenerating fixes it.

  Repair is idempotent because keys are content-addressed: the same text gives
  the same key and the same path, so a file that was fine is rewritten with the
  same bytes. Each clip is re-synthesized in the voice it was recorded with -
  that voice is part of its key and of how its lines are heard, dialogue lines
  included - so a voice-mapped clip is repaired like any other. Clips recorded
  by another provider are left alone; this configuration cannot reproduce
  their key. See `Hanguko.Audio.orphaned_clips/1`.

  Takes the same options as `generate/2`.
  """
  def repair(opts \\ []) do
    {repaired, failed} =
      opts
      |> Audio.orphaned_clips()
      |> tally(opts, fn clip ->
        {clip.text, Audio.rewrite_clip(clip, Keyword.put(opts, :voice, clip.voice))}
      end)

    %{repaired: repaired, failed: failed}
  end

  # An entry is a text or a {text, opts} pair; the pair's opts are merged over
  # the batch's own for that entry's clip.
  defp normalize(entries) do
    Enum.map(entries, fn
      {text, opts} when is_binary(text) and is_list(opts) -> {text, opts}
      text when is_binary(text) -> {text, []}
    end)
  end

  # One clip per clip key: the same text given twice, or twice under options
  # that key the same clip, is bought once.
  defp dedupe(entries, opts) do
    Enum.uniq_by(entries, &clip_key(&1, opts))
  end

  defp texts_of(entries), do: Enum.map(entries, &elem(&1, 0))

  defp clip_key({text, entry_opts}, opts),
    do: Audio.clip_key(text, Keyword.merge(opts, entry_opts))

  # The entries whose clip is not stored yet. A clip's key includes its
  # options, so the lookup goes out once per distinct set of merged options
  # rather than once per entry - and it is the merged options that key the
  # clip, so a per-entry option of any kind is honored here, exactly as it is
  # for synthesis and de-duplication.
  defp missing_entries(entries, opts) do
    stored_by_opts =
      entries
      |> Enum.group_by(&entry_opts(&1, opts))
      |> Map.new(fn {opts, grouped} ->
        {opts, Audio.urls_for(texts_of(grouped), opts)}
      end)

    Enum.reject(entries, fn entry ->
      Map.has_key?(Map.fetch!(stored_by_opts, entry_opts(entry, opts)), elem(entry, 0))
    end)
  end

  defp entry_opts({_text, entry_opts}, opts), do: Keyword.merge(opts, entry_opts)

  defp resolve_missing(entries, opts) do
    case Keyword.pop(opts, :missing) do
      {nil, opts} ->
        entries = entries |> normalize() |> dedupe(opts)
        {entries, missing_entries(entries, opts), opts}

      {missing, opts} when is_list(missing) ->
        entries = entries |> normalize() |> dedupe(opts)
        missing_keys = MapSet.new(normalize(missing), &clip_key(&1, opts))

        missing = Enum.filter(entries, &MapSet.member?(missing_keys, clip_key(&1, opts)))
        {entries, missing, opts}

      {invalid, _opts} ->
        raise ArgumentError, "expected :missing to be a list of entries, got: #{inspect(invalid)}"
    end
  end

  # What `generate/2` would synthesize for `entries`, as the entries themselves
  # - so their per-entry options survive into the synthesis - and the
  # characters they would spend. Empty when audio is disabled: nothing can be
  # matched to a clip without a provider to key it by.
  defp missing_and_characters(entries, opts) do
    if Audio.enabled?(opts) do
      {_entries, missing, opts} = resolve_missing(entries, opts)
      {missing, characters(texts_of(missing)), opts}
    else
      {[], 0, opts}
    end
  end

  # Runs `fun` over `items` with bounded concurrency, counting the successes
  # and pairing each failure with the text it was for. `timeout: :infinity`
  # because the provider already bounds its own attempts, and a clip that took
  # longer than some arbitrary limit has still been paid for.
  defp tally(items, opts, fun) do
    {ok, failed} =
      items
      |> Task.async_stream(fun,
        max_concurrency: Keyword.get(opts, :max_concurrency, @max_concurrency),
        timeout: :infinity
      )
      |> Enum.reduce({0, []}, fn
        {:ok, {_text, {:ok, _clip}}}, {ok, failed} -> {ok + 1, failed}
        {:ok, {text, {:error, reason}}}, {ok, failed} -> {ok, [{text, reason} | failed]}
      end)

    {ok, Enum.reverse(failed)}
  end

  defp characters(texts) do
    Enum.reduce(texts, 0, &(String.length(Audio.canonical(&1)) + &2))
  end
end
