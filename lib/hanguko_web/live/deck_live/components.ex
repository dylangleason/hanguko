defmodule HangukoWeb.DeckLive.Components do
  @moduledoc """
  Components shared by the deck pages.
  """
  use HangukoWeb, :html

  alias Hanguko.Content.{Deck, Item}
  alias HangukoWeb.ComprehensionMaterial
  import HangukoWeb.StudyComponents, only: [complete_badge: 1]

  @doc """
  Adds or removes a deck from the user's studies (sends `toggle_enroll`).
  Anonymous visitors get a link to log in instead.
  """
  attr :id, :string, required: true
  attr :deck, Deck, required: true
  attr :enrolled, :boolean, required: true
  attr :current_scope, :any, required: true

  def enroll_button(assigns) do
    ~H"""
    <%= if @current_scope do %>
      <button
        id={@id}
        type="button"
        phx-click="toggle_enroll"
        phx-value-id={@deck.id}
        aria-pressed={to_string(@enrolled)}
        title={if(@enrolled, do: "Click to stop studying this deck")}
        class={[
          "group relative z-10 inline-flex shrink-0 cursor-pointer items-center gap-1.5 rounded-field px-3 py-1.5 text-sm font-medium transition active:scale-[0.97]",
          "phx-click-loading:opacity-60",
          if(@enrolled,
            do: "bg-success/15 text-success hover:bg-error/10 hover:text-error",
            else: "bg-primary text-primary-content shadow-sm hover:brightness-110"
          )
        ]}
      >
        <%= if @enrolled do %>
          <.icon name="hero-check" class="size-4 group-hover:hidden" />
          <.icon name="hero-x-mark" class="hidden size-4 group-hover:inline-block" />
          <span class="group-hover:hidden">Studying</span>
          <span class="hidden group-hover:inline">Remove</span>
        <% else %>
          <.icon name="hero-plus" class="size-4" /> Study
        <% end %>
      </button>
    <% else %>
      <.link
        id={@id}
        navigate={~p"/users/log-in"}
        class="relative z-10 inline-flex shrink-0 items-center gap-1.5 rounded-field border border-base-300 px-3 py-1.5 text-sm font-medium text-base-content/70 transition hover:border-base-content/30"
      >
        <.icon name="hero-lock-closed" class="size-4" /> Log in to study
      </.link>
    <% end %>
    """
  end

  @doc """
  A deck's section of comprehension material — readings or dialogues —
  grouped by what the learner can do with it: material that is ready to read,
  completed, and locked behind dependencies not yet in the Learned State.

  `kind` is `"reading"` or `"dialogue"`, and names the rows and buttons
  (`reading-<id>`, `read-reading-<slug>`, `reading-dependencies-<id>`), the
  heading, and the path each row links to (see
  `HangukoWeb.ComprehensionMaterial`). The three groups are LiveView streams
  consumed as `{dom_id, material}` pairs; the `*_count` assigns say how many
  each holds, since streams cannot be counted or tested for emptiness.
  `unmet` maps a material's id to its `%{unmet?: boolean, items: [...],
  grammar_points: [...]}` unmet dependencies, as
  `Hanguko.Progress.unmet_reading_dependencies/2` and
  `unmet_dialogue_dependencies/2` return them.
  """
  attr :id, :string, required: true, doc: "the section's DOM id, e.g. \"readings\""
  attr :kind, :string, required: true, values: ~w(reading dialogue)
  attr :ready, :any, required: true, doc: "the ready group's stream"
  attr :ready_count, :integer, required: true
  attr :completed, :any, required: true, doc: "the completed group's stream"
  attr :completed_count, :integer, required: true
  attr :locked, :any, required: true, doc: "the locked group's stream"
  attr :locked_count, :integer, required: true
  attr :unmet, :map, required: true

  def comprehension_section(assigns) do
    ~H"""
    <section
      :if={@ready_count + @completed_count + @locked_count > 0}
      id={@id}
      class="mt-6 rounded-box border border-base-300 bg-base-100 p-4"
    >
      <h2 class="text-lg font-bold tracking-tight">{section_title(@kind)}</h2>

      <div :if={@ready_count > 0} id={"#{@id}-ready"} class="mt-3">
        <h3 class="text-xs font-semibold tracking-wide text-base-content/50 uppercase">
          Ready to read
        </h3>
        <ul id={"deck-ready-#{@id}"} class="mt-1 divide-y divide-base-200">
          <.material_row
            :for={{dom_id, material} <- @ready}
            dom_id={dom_id}
            material={material}
            kind={@kind}
          />
        </ul>
      </div>

      <div :if={@completed_count > 0} id={"#{@id}-completed"} class="mt-4">
        <h3 class="text-xs font-semibold tracking-wide text-base-content/50 uppercase">
          Completed
        </h3>
        <ul class="mt-1 divide-y divide-base-200">
          <.material_row
            :for={{dom_id, material} <- @completed}
            dom_id={dom_id}
            material={material}
            kind={@kind}
            completed={true}
          />
        </ul>
      </div>

      <div :if={@locked_count > 0} id={"#{@id}-locked"} class="mt-4">
        <h3 class="text-xs font-semibold tracking-wide text-base-content/50 uppercase">
          Locked
        </h3>
        <ul class="mt-1 divide-y divide-base-200">
          <li
            :for={{dom_id, material} <- @locked}
            id={dom_id}
            class="py-2.5"
          >
            <div class="flex items-start gap-2">
              <.icon
                name="hero-lock-closed"
                class="mt-0.5 size-4 shrink-0 text-base-content/40"
              />
              <div class="min-w-0">
                <p class="font-semibold">
                  {material.title}
                  <.korean
                    :if={material.title_ko}
                    class="ml-1 text-sm font-normal text-base-content/60"
                  >
                    ({material.title_ko})
                  </.korean>
                </p>
                <p class="text-xs text-base-content/50">{meta(material, @kind)}</p>
                <p class="mt-1 text-xs font-medium text-base-content/60">Learn first:</p>
                <ul
                  id={"#{@kind}-dependencies-#{material.id}"}
                  class="mt-0.5 space-y-0.5"
                >
                  <li
                    :for={item <- @unmet[material.id].items}
                    id={"#{@kind}-dependency-item-#{material.id}-#{item.id}"}
                    class="text-xs text-base-content/60"
                  >
                    <.korean class="font-medium">{item.korean}</.korean>
                    ({Enum.join(Item.meanings(item), ", ")})
                  </li>
                  <li
                    :for={point <- @unmet[material.id].grammar_points}
                    id={"#{@kind}-dependency-grammar-#{material.id}-#{point.id}"}
                    class="text-xs text-base-content/60"
                  >
                    {point.title}
                  </li>
                </ul>
              </div>
            </div>
          </li>
        </ul>
      </div>
    </section>
    """
  end

  # One row of the ready or completed group: the material's title and meta,
  # and the button that opens it — with the completed badge beside the
  # button when the material is completed.
  attr :dom_id, :string, required: true
  attr :material, :map, required: true
  attr :kind, :string, required: true
  attr :completed, :boolean, default: false

  defp material_row(assigns) do
    ~H"""
    <li id={@dom_id} class="flex items-center justify-between py-2.5">
      <div>
        <.link
          navigate={ComprehensionMaterial.path(@kind, @material.slug)}
          class="font-semibold text-primary hover:underline"
        >
          {@material.title}
          <.korean
            :if={@material.title_ko}
            class="ml-1 text-sm font-normal text-base-content/60"
          >
            ({@material.title_ko})
          </.korean>
        </.link>
        <p class="text-xs text-base-content/50">{meta(@material, @kind)}</p>
      </div>
      <div class="flex items-center gap-2">
        <.complete_badge kind={@kind} item={@material} completed={@completed} class="h-6 w-6" />
        <.link
          navigate={ComprehensionMaterial.path(@kind, @material.slug)}
          id={"read-#{@kind}-#{@material.slug}"}
          class="rounded-field border border-base-300 px-3 py-1 text-xs font-medium transition hover:bg-base-200"
        >
          Read
        </.link>
      </div>
    </li>
    """
  end

  # The section heading names the kind of material, not the section's DOM id.
  defp section_title("reading"), do: "Readings"
  defp section_title("dialogue"), do: "Dialogues"

  defp meta(material, "reading"),
    do: "Level #{material.level} · #{length(material.paragraphs)} paragraphs"

  defp meta(material, "dialogue"),
    do: "Level #{material.level} · #{length(material.lines)} lines"
end
