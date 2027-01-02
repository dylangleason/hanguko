defmodule HangukoWeb.Endpoint do
  use Phoenix.Endpoint, otp_app: :hanguko

  @session_options [
    store: :cookie,
    key: "_hanguko_key",
    signing_salt: "+o+Z8n2L",
    same_site: "Lax"
  ]

  @audio_prefix Application.compile_env!(:hanguko, [Hanguko.Audio, :storage_url_prefix])

  socket "/live", Phoenix.LiveView.Socket,
    websocket: [connect_info: [session: @session_options]],
    longpoll: [connect_info: [session: @session_options]]

  plug Plug.Static,
    at: @audio_prefix,
    from: {Hanguko.Audio.Storage.Local, :root, []},
    cache_control_for_etags: "public, max-age=31536000, immutable"

  plug Plug.Static,
    at: "/",
    from: :hanguko,
    gzip: not code_reloading?,
    only: HangukoWeb.static_paths(),
    raise_on_missing_only: code_reloading?

  if code_reloading? do
    socket "/phoenix/live_reload/socket", Phoenix.LiveReloader.Socket
    plug Phoenix.LiveReloader
    plug Phoenix.CodeReloader
    plug Phoenix.Ecto.CheckRepoStatus, otp_app: :hanguko
  end

  plug Phoenix.LiveDashboard.RequestLogger,
    param_key: "request_logger",
    cookie_key: "request_logger"

  plug Plug.RequestId
  plug Plug.Telemetry, event_prefix: [:phoenix, :endpoint]

  plug Plug.Parsers,
    parsers: [:urlencoded, :multipart, :json],
    pass: ["*/*"],
    json_decoder: Phoenix.json_library()

  plug Plug.MethodOverride
  plug Plug.Head
  plug Plug.Session, @session_options
  plug HangukoWeb.Router
end
