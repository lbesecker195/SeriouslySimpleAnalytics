defmodule WebAnalyticsWeb.Plugs.Cors do
  @moduledoc """
  Opens the tracker script and the collect endpoint to any origin.

  Both are public by design: the script is served to every visitor of every
  tracked site, and the collector accepts anonymous beacons. Neither reads
  cookies or returns data, so a wildcard origin grants nothing that a plain
  HTTP client could not already do.
  """
  import Plug.Conn

  @behaviour Plug

  @impl true
  def init(opts) do
    %{
      methods: Keyword.get(opts, :methods, "POST, GET, OPTIONS"),
      headers: Keyword.get(opts, :headers),
      expose: Keyword.get(opts, :expose)
    }
  end

  @impl true
  def call(conn, opts) do
    conn
    |> put_resp_header("access-control-allow-origin", origin(conn))
    |> put_resp_header("access-control-allow-methods", opts.methods)
    |> put_resp_header("access-control-allow-headers", allow_headers(conn, opts.headers))
    |> put_resp_header("access-control-max-age", "86400")
    |> expose(opts.expose)
    |> handle_preflight()
  end

  defp expose(conn, nil), do: conn
  defp expose(conn, headers), do: put_resp_header(conn, "access-control-expose-headers", headers)

  defp origin(conn) do
    case get_req_header(conn, "origin") do
      [origin | _] when origin != "" -> origin
      _ -> "*"
    end
  end

  # A fixed allow-list breaks for any client environment that injects its own
  # headers a page author never asked for and cannot remove — notably Android
  # WebView, which adds X-Requested-With to every request. Reflecting back
  # whatever the preflight actually asked for costs this endpoint nothing (it
  # is anonymous and cookie-free already) and matches how `origin/1` already
  # reflects the Origin header instead of maintaining an allow-list of those.
  defp allow_headers(_conn, headers) when is_binary(headers), do: headers

  defp allow_headers(conn, nil) do
    case get_req_header(conn, "access-control-request-headers") do
      [headers | _] when headers != "" -> headers
      _ -> "content-type"
    end
  end

  defp handle_preflight(%Plug.Conn{method: "OPTIONS"} = conn) do
    conn |> send_resp(204, "") |> halt()
  end

  defp handle_preflight(conn), do: conn
end
