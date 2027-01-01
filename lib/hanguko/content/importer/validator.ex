defmodule Hanguko.Content.Importer.Validator do
  @moduledoc """
  Validates shape, keys, defaults, and variant links of content packs.
  """
  alias Hanguko.Content.Importer.Pack

  @top_level_keys ~w(deck defaults items grammar readings dialogues)
  @deck_keys ~w(slug title title_ko kind level position description)
  @item_keys ~w(key kind korean romanization meaning part_of_speech hint notes tags metadata cloze)
  @grammar_keys ~w(slug title pattern summary level position explanation formation examples)
  @reading_keys ~w(slug title title_ko level position paragraphs dependencies)
  @paragraph_keys ~w(korean translation english)
  @dialogue_keys ~w(slug title title_ko level position speakers lines dependencies)
  @line_keys ~w(speaker korean translation english)
  @speaker_keys ~w(name voice)
  @dependency_keys ~w(items grammar_points)

  @deck_defaults %{"title_ko" => nil, "description" => nil, "level" => 1, "position" => 0}
  @item_defaults %{
    "romanization" => nil,
    "part_of_speech" => nil,
    "hint" => nil,
    "notes" => nil,
    "cloze" => nil,
    "tags" => [],
    "metadata" => %{}
  }

  @doc """
  Validates a list of raw packs loaded from disk.

  Returns `{:ok, validated_packs}` or `{:error, messages}`.
  """
  def validate(raw_packs) when is_list(raw_packs) do
    with {:ok, packs} <- raw_packs |> Enum.map(&validate_pack/1) |> collect_errors(),
         {:ok, resolved} <- resolve_dependencies(packs) do
      {:ok, resolved}
    end
  end

  defp collect_errors(results) do
    case Enum.flat_map(results, fn
           {:error, errors} -> errors
           {:ok, _} -> []
         end) do
      [] -> {:ok, Enum.map(results, fn {:ok, pack} -> pack end)}
      errors -> {:error, errors}
    end
  end

  # Dependencies are resolved against the whole batch of packs, not the
  # database: a dialogue or reading may only depend on what the curriculum being
  # imported declares, so a dependency that names nothing is caught here, at
  # import time, rather than locking the material forever at runtime. A bare
  # item key names an item of the material's own deck; a reference containing a
  # slash is already the item's full source key, so it can name an item of any
  # deck. Grammar points are named by their globally unique slug.
  defp resolve_dependencies(packs) do
    item_keys = MapSet.new(Pack.all_source_keys(packs))
    grammar_slugs = MapSet.new(for pack <- packs, point <- pack.grammar, do: point.slug)

    errors =
      Enum.flat_map(packs, fn pack ->
        Enum.flat_map(pack.readings ++ pack.dialogues, fn comprehension ->
          dependency_errors(comprehension, pack.slug, item_keys, grammar_slugs)
        end)
      end)

    case errors do
      [] ->
        {:ok,
         Enum.map(packs, fn pack ->
           %{
             pack
             | readings:
                 Enum.map(pack.readings, fn reading ->
                   Map.put(reading, :dependencies, resolve_dependencies_for(reading, pack.slug))
                 end),
               dialogues:
                 Enum.map(pack.dialogues, fn dialogue ->
                   Map.put(dialogue, :dependencies, resolve_dependencies_for(dialogue, pack.slug))
                 end)
           }
         end)}

      errors ->
        {:error, errors}
    end
  end

  defp dependency_errors(comprehension, deck_slug, item_keys, grammar_slugs) do
    label = comprehension.label

    item_errors =
      for ref <- comprehension.dependencies.items,
          qualified = qualify_item_reference(ref, deck_slug),
          not MapSet.member?(item_keys, qualified) do
        "#{label}: dependency item #{inspect(ref)} is not an item in any pack"
      end

    grammar_errors =
      for slug <- comprehension.dependencies.grammar_points,
          not MapSet.member?(grammar_slugs, slug) do
        "#{label}: dependency grammar point #{inspect(slug)} is not a grammar point in any pack"
      end

    item_errors ++ grammar_errors
  end

  defp resolve_dependencies_for(comprehension, deck_slug) do
    %{items: items, grammar_points: grammar_points} = comprehension.dependencies

    %{
      items: items |> Enum.map(&qualify_item_reference(&1, deck_slug)) |> Enum.uniq(),
      grammar_points: Enum.uniq(grammar_points)
    }
  end

  defp qualify_item_reference(ref, deck_slug) do
    if String.contains?(ref, "/"), do: ref, else: "#{deck_slug}/#{ref}"
  end

  @doc """
  Validates a single raw pack map `%{file: file_name, doc: parsed_yaml}`.
  """
  def validate_pack(%{file: name, doc: %{"deck" => deck} = doc}) when is_map(deck) do
    defaults = Map.get(doc, "defaults") || %{}
    raw_items = Map.get(doc, "items") || []
    raw_grammar = Map.get(doc, "grammar") || []
    raw_readings = Map.get(doc, "readings") || []
    raw_dialogues = Map.get(doc, "dialogues") || []

    # Anything that isn't shaped like a pack is reported on its own:
    # there is nothing to walk through afterwards.
    case shape_errors(name, raw_items, raw_grammar, raw_readings, raw_dialogues) do
      [] ->
        errors =
          unknown_keys(doc, @top_level_keys, name) ++
            unknown_keys(deck, @deck_keys, "#{name}: deck") ++
            unknown_keys(defaults, @item_keys, "#{name}: defaults")

        deck_attrs = @deck_defaults |> Map.merge(deck) |> Map.put("retired", false)
        slug = to_string(deck["slug"])

        items =
          raw_items
          |> Enum.with_index(1)
          |> Enum.map(fn {raw, i} ->
            build_item(raw, i, "#{name}: item #{i}", defaults, slug)
          end)

        grammar =
          build_grammar(raw_grammar, defaults, slug, name, length(items), deck_attrs["level"])

        readings =
          build_readings(raw_readings, name, deck_attrs["level"])

        dialogues =
          build_dialogues(raw_dialogues, name, deck_attrs["level"])

        pack = %{
          file: name,
          slug: slug,
          deck: deck_attrs,
          items: items,
          grammar: grammar,
          readings: readings,
          dialogues: dialogues
        }

        all_items = Pack.all_items(pack)

        item_errors =
          Enum.flat_map(all_items, &elem(&1, 2)) ++
            variant_errors(all_items, slug) ++
            Enum.flat_map(grammar, & &1.errors)

        reading_errors = Enum.flat_map(readings, & &1.errors)
        dialogue_errors = Enum.flat_map(dialogues, & &1.errors)

        case errors ++ item_errors ++ reading_errors ++ dialogue_errors do
          [] -> {:ok, pack}
          errors -> {:error, errors}
        end

      errors ->
        {:error, errors}
    end
  end

  def validate_pack(%{file: name}) do
    {:error, ["#{name}: expected a top-level `deck` map"]}
  end

  defp build_item(raw, position, what, defaults, slug) when is_map(raw) do
    attrs = @item_defaults |> Map.merge(defaults) |> Map.merge(raw)
    key = attrs["key"] || attrs["korean"]
    source_key = if key, do: "#{slug}/#{key}", else: "#{slug}/##{position}"
    label = "#{what} (#{key || "no key"})"

    attrs =
      attrs
      |> Map.delete("key")
      |> Map.merge(%{"source_key" => source_key, "position" => position, "retired" => false})
      |> qualify_variant(slug)

    {label, attrs, unknown_keys(raw, @item_keys, label)}
  end

  defp build_item(_raw, _position, what, _defaults, _slug),
    do: {nil, nil, ["#{what} must be a map"]}

  # A pack names a variant by the other item's key; it is stored as that
  # item's full source key, so it stays unambiguous across decks.
  defp qualify_variant(%{"metadata" => %{"variant_of" => key} = metadata} = attrs, slug)
       when is_binary(key) or is_integer(key) do
    %{attrs | "metadata" => %{metadata | "variant_of" => "#{slug}/#{key}"}}
  end

  defp qualify_variant(attrs, _slug), do: attrs

  # Variants are shown next to each other, so each must name a different
  # item in the same pack: one of its plain items or grammar examples. A
  # pair is linked from one side only; linked from both, each form would be
  # listed twice.
  defp variant_errors(items, slug) do
    {order, targets} =
      items
      |> Enum.with_index()
      |> Enum.reduce({%{}, %{}}, fn
        {{_label, %{"source_key" => key} = attrs, _errors}, index}, {order, targets} ->
          order = Map.put(order, key, index)

          targets =
            case attrs do
              %{"metadata" => %{"variant_of" => target}} when is_binary(target) ->
                Map.put(targets, key, target)

              _ ->
                targets
            end

          {order, targets}

        _other, acc ->
          acc
      end)

    Enum.flat_map(items, fn
      {label, %{"source_key" => key, "metadata" => %{"variant_of" => target}}, _errors}
      when is_binary(target) ->
        cond do
          target == key ->
            ["#{label}: variant_of can't point at the item itself"]

          # Reported once, on the later item of the pair.
          targets[target] == key and order[target] < order[key] ->
            other = String.replace_prefix(target, slug <> "/", "")

            [
              "#{label}: variant_of #{inspect(other)} already names this item as its variant; " <>
                "link the pair from one side only"
            ]

          Map.has_key?(order, target) ->
            []

          true ->
            key = String.replace_prefix(target, slug <> "/", "")
            ["#{label}: variant_of #{inspect(key)} is not an item in this deck"]
        end

      {label, %{"metadata" => %{"variant_of" => target}}, _errors} when not is_nil(target) ->
        ["#{label}: variant_of must be the key of another item"]

      _ ->
        []
    end)
  end

  defp shape_errors(file, items, grammar, readings, dialogues) do
    cond do
      not is_list(items) ->
        ["#{file}: `items` must be a list"]

      not is_list(grammar) ->
        ["#{file}: `grammar` must be a list"]

      not is_list(readings) ->
        ["#{file}: `readings` must be a list"]

      not is_list(dialogues) ->
        ["#{file}: `dialogues` must be a list"]

      items == [] and grammar == [] and readings == [] and dialogues == [] ->
        ["#{file}: needs `items`, `grammar`, `readings`, `dialogues`, or any combination"]

      true ->
        []
    end
  end

  # Each grammar point becomes a lesson plus, from its `examples`, sentence
  # items in the same deck. Their positions continue after the plain items.
  defp build_grammar(raw_grammar, defaults, slug, file, item_count, deck_level) do
    {points, _} =
      Enum.map_reduce(Enum.with_index(raw_grammar, 1), item_count, fn {raw, index}, position ->
        build_point(raw, index, position, defaults, slug, file, deck_level)
      end)

    points
  end

  defp build_point(raw, index, position, defaults, slug, file, deck_level) when is_map(raw) do
    label = "#{file}: grammar #{index} (#{raw["slug"] || "no slug"})"
    examples = List.wrap(raw["examples"])

    attrs =
      raw
      |> Map.delete("examples")
      |> Map.put("retired", false)
      # A point sits at its deck's level, in file order, unless it says
      # otherwise.
      |> Map.put_new("level", deck_level)
      |> Map.put_new("position", index)

    built =
      examples
      |> Enum.with_index(1)
      |> Enum.map(fn {example, i} ->
        example = if is_map(example), do: Map.put_new(example, "kind", "sentence"), else: example
        build_item(example, position + i, "#{label} example #{i}", defaults, slug)
      end)

    errors =
      unknown_keys(raw, @grammar_keys, label) ++
        if examples == [], do: ["#{label}: needs at least one example"], else: []

    point = %{
      label: label,
      slug: to_string(raw["slug"]),
      attrs: attrs,
      examples: built,
      errors: errors
    }

    {point, position + length(examples)}
  end

  defp build_point(_raw, index, position, _defaults, _slug, file, _deck_level) do
    point = %{
      label: nil,
      slug: nil,
      attrs: nil,
      examples: [],
      errors: ["#{file}: grammar #{index} must be a map"]
    }

    {point, position}
  end

  defp build_readings(raw_readings, file, deck_level) do
    raw_readings
    |> Enum.with_index(1)
    |> Enum.map(fn {raw, index} ->
      build_reading(raw, index, file, deck_level)
    end)
  end

  defp build_reading(raw, index, file, deck_level) when is_map(raw) do
    label = "#{file}: reading #{index} (#{raw["slug"] || "no slug"})"
    raw_paragraphs = raw["paragraphs"] |> List.wrap()
    paragraphs = Enum.map(raw_paragraphs, &normalize_paragraph/1)
    {dependencies, dependency_errors} = normalize_dependencies(raw["dependencies"], label)

    paragraph_errors =
      raw_paragraphs
      |> Enum.with_index(1)
      |> Enum.flat_map(fn
        {p, i} when is_map(p) ->
          unknown_keys(p, @paragraph_keys, "#{label} paragraph #{i}") ++
            translation_errors(p, "#{label} paragraph #{i}")

        _ ->
          []
      end)

    attrs =
      raw
      |> Map.delete("dependencies")
      |> Map.put("paragraphs", paragraphs)
      |> Map.put("retired", false)
      |> Map.put_new("level", deck_level)
      |> Map.put_new("position", index)

    errors =
      unknown_keys(raw, @reading_keys, label) ++
        paragraph_errors ++
        dependency_errors ++
        if paragraphs == [], do: ["#{label}: needs at least one paragraph"], else: []

    %{
      label: label,
      slug: to_string(raw["slug"]),
      attrs: attrs,
      dependencies: dependencies,
      errors: errors
    }
  end

  defp build_reading(_raw, index, file, _deck_level) do
    %{
      label: nil,
      slug: nil,
      attrs: nil,
      dependencies: %{items: [], grammar_points: []},
      errors: ["#{file}: reading #{index} must be a map"]
    }
  end

  defp build_dialogues(raw_dialogues, file, deck_level) do
    raw_dialogues
    |> Enum.with_index(1)
    |> Enum.map(fn {raw, index} ->
      build_dialogue(raw, index, file, deck_level)
    end)
  end

  defp build_dialogue(raw, index, file, deck_level) when is_map(raw) do
    label = "#{file}: dialogue #{index} (#{raw["slug"] || "no slug"})"
    {speakers, speaker_errors} = normalize_speakers(raw["speakers"], label)
    {lines, line_errors} = normalize_lines(raw["lines"] || [], label)
    {dependencies, dependency_errors} = normalize_dependencies(raw["dependencies"], label)

    attrs =
      raw
      |> Map.delete("dependencies")
      |> Map.put("speakers", speakers)
      |> Map.put("lines", lines)
      |> Map.put("retired", false)
      |> Map.put_new("level", deck_level)
      |> Map.put_new("position", index)

    errors =
      unknown_keys(raw, @dialogue_keys, label) ++
        speaker_errors ++
        line_errors ++
        dependency_errors ++
        if lines == [], do: ["#{label}: needs at least one line"], else: []

    %{
      label: label,
      slug: to_string(raw["slug"]),
      attrs: attrs,
      dependencies: dependencies,
      errors: errors
    }
  end

  defp build_dialogue(_raw, index, file, _deck_level) do
    %{
      label: nil,
      slug: nil,
      attrs: nil,
      dependencies: %{items: [], grammar_points: []},
      errors: ["#{file}: dialogue #{index} must be a map"]
    }
  end

  # A dialogue's `speakers:` is its Voice Mapping: every speaker a line can
  # name, with the display name and the text-to-speech voice the speaker is
  # heard with. Whether a line's speaker is declared is checked by the
  # changeset, once both maps are built.
  defp normalize_speakers(nil, label),
    do: {%{}, ["#{label}: needs a `speakers:` mapping each line's speaker names"]}

  defp normalize_speakers(speakers, label) when is_map(speakers) do
    errors =
      Enum.flat_map(speakers, fn {id, speaker} ->
        speaker_errors(speaker, "#{label} speaker #{id}")
      end)

    normalized =
      Map.new(speakers, fn {id, speaker} -> {to_string(id), normalize_speaker(speaker)} end)

    {normalized, errors}
  end

  defp normalize_speakers(_other, label),
    do: {%{}, ["#{label}: speakers must be a map of speaker id to name and voice"]}

  defp speaker_errors(speaker, label) when is_map(speaker) do
    unknown_keys(speaker, @speaker_keys, label) ++
      text_field_errors(speaker, ~w(name voice), label)
  end

  defp speaker_errors(_speaker, label), do: ["#{label}: must be a map"]

  defp normalize_speaker(speaker) when is_map(speaker) do
    %{"name" => speaker["name"], "voice" => speaker["voice"]}
  end

  defp normalize_speaker(_other), do: %{"name" => nil, "voice" => nil}

  defp normalize_lines(lines, label) when is_list(lines) do
    {normalized, errors} =
      lines
      |> Enum.with_index(1)
      |> Enum.map(fn {line, index} ->
        normalize_line(line, "#{label} line #{index}")
      end)
      |> Enum.reduce({[], []}, fn {line, line_errors}, {acc_lines, acc_errors} ->
        {[line | acc_lines], acc_errors ++ line_errors}
      end)

    {Enum.reverse(normalized), errors}
  end

  defp normalize_lines(_other, label), do: {[], ["#{label}: lines must be a list"]}

  defp normalize_line(line, label) when is_map(line) do
    errors = unknown_keys(line, @line_keys, label) ++ translation_errors(line, label)

    translation =
      cond do
        clean_text?(line["translation"]) -> line["translation"]
        clean_text?(line["english"]) -> line["english"]
        true -> nil
      end

    normalized = %{
      "speaker" => line["speaker"],
      "korean" => line["korean"],
      "translation" => translation
    }

    {normalized, errors}
  end

  defp normalize_line(_other, label),
    do: {%{}, ["#{label}: must be a map with `speaker` and `korean` text"]}

  # A reading's `dependencies:` names what must be learned before it
  # unlocks. Both lists are optional; the shape is checked here, and whether
  # what they name exists is checked against the whole batch of packs once
  # every pack has been validated (see `resolve_dependencies/1`).
  defp normalize_dependencies(nil, _label), do: {%{items: [], grammar_points: []}, []}

  defp normalize_dependencies(dependencies, label) when is_map(dependencies) do
    errors =
      unknown_keys(dependencies, @dependency_keys, label) ++
        dependency_list_errors(dependencies, label)

    normalized = %{
      items: List.wrap(dependencies["items"]),
      grammar_points: List.wrap(dependencies["grammar_points"])
    }

    {normalized, errors}
  end

  defp normalize_dependencies(_other, label),
    do: {%{items: [], grammar_points: []}, ["#{label}: dependencies must be a map"]}

  defp dependency_list_errors(dependencies, label) do
    for key <- @dependency_keys,
        value = dependencies[key],
        not is_nil(value) and not (is_list(value) and Enum.all?(value, &clean_text?/1)) do
      "#{label}: dependencies #{key} must be a list of text"
    end
  end

  defp normalize_paragraph(text) when is_binary(text) do
    %{"korean" => text, "translation" => nil}
  end

  defp normalize_paragraph(%{"korean" => korean} = p) when is_binary(korean) do
    translation =
      cond do
        clean_text?(p["translation"]) -> p["translation"]
        clean_text?(p["english"]) -> p["english"]
        true -> nil
      end

    %{"korean" => korean, "translation" => translation}
  end

  defp normalize_paragraph(other), do: other

  defp clean_text?(text) when is_binary(text), do: String.trim(text) != ""
  defp clean_text?(_), do: false

  defp translation_errors(p, label), do: text_field_errors(p, ~w(translation english), label)

  defp text_field_errors(map, keys, label) do
    for key <- keys,
        Map.has_key?(map, key),
        val = map[key],
        not is_nil(val) and not is_binary(val) do
      "#{label}: #{key} must be text"
    end
  end

  defp unknown_keys(map, allowed, label) do
    case Map.keys(map) -- allowed do
      [] -> []
      keys -> ["#{label}: unknown keys #{Enum.join(keys, ", ")}"]
    end
  end
end
