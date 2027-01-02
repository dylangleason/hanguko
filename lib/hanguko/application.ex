defmodule Hanguko.Application do
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    children = [
      HangukoWeb.Telemetry,
      Hanguko.Repo,
      {DNSCluster, query: Application.get_env(:hanguko, :dns_cluster_query) || :ignore},
      {Phoenix.PubSub, name: Hanguko.PubSub},
      Hanguko.Audio.RateLimiter,
      HangukoWeb.Endpoint
    ]

    opts = [strategy: :one_for_one, name: Hanguko.Supervisor]
    Supervisor.start_link(children, opts)
  end

  @impl true
  def config_change(changed, _new, removed) do
    HangukoWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end
