defmodule WebAnalyticsWeb.AdminLive do
  @moduledoc """
  The operator's view of the whole deployment.

  The page ticks every ten seconds. The live panel is asked for on every tick,
  the counters too but they are served from a shared cache for thirty seconds,
  and the tables and breakdowns underneath only every sixth tick, because they
  walk the tables properly.

  Nothing here queries in the LiveView process. Each part is loaded with
  `start_async/3` through `WebAnalytics.Admin.Cache`, so the page renders
  straight away and fills in, any number of open tabs cost the database one
  computation per part, and a tab nobody can see stops asking. Before this, a
  single page load ran every query four times (mount and handle_params, once
  for the HTTP render and again on connect), took 10-47 seconds on a busy
  deployment, missed LiveView's ten-second join timeout and reloaded itself —
  on a box that is also serving the application it is reporting on.

  The sections it shows are whatever the deployment actually has: a box with no
  crawler traffic does not get an empty crawler table.
  """
  use WebAnalyticsWeb, :live_view

  # Only the one component: this module defines its own num/1 and duration/1,
  # and importing the rest would collide with them.
  import WebAnalyticsWeb.DashboardComponents,
    only: [live_sparkline: 1, masked_ip: 1, referrer: 1, referrer_title: 1, stat: 1, user_chip: 1]

  require Logger

  alias WebAnalytics.Admin
  alias WebAnalytics.Admin.Cache
  alias WebAnalytics.Admin.Host

  @counter_ms 10_000

  # Detail is refreshed every sixth counter tick, i.e. once a minute.
  @detail_every 6

  # How old each part may be when the shared cache hands it to a tab. The live
  # panel is about the last thirty seconds, so it is recomputed on every tick;
  # the counters are totals that barely move between ticks; the tables are
  # only asked for once a minute anyway.
  @live_ttl_ms 5_000
  @counters_ttl_ms 30_000
  @detail_ttl_ms 60_000

  @parts [:live, :counters, :sites, :detail]

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      :timer.send_interval(@counter_ms, self(), :tick)
      # CPU is a rate, so the first reading needs a second sample. Taking it a
      # second from now rather than waiting for the first tick means the number
      # appears almost immediately instead of after a blank ten seconds.
      Process.send_after(self(), :prime_cpu, 1_000)
    end

    {:ok,
     socket
     |> assign(:page_title, "Admin")
     |> assign(:tick, 0)
     |> assign(:tick_seconds, div(@counter_ms, 1000))
     |> assign(:counter_seconds, div(@counters_ttl_ms, 1000))
     |> assign(:visible, true)
     |> assign(:system, Admin.system())
     |> assign(:admins, WebAnalytics.Accounts.list_admins())
     |> assign(:cpu_sample, Host.cpu_sample())
     |> assign(:cpu_util, nil)
     |> assign(:cpu_window, nil)
     |> assign(:site_window, :day)
     |> assign(:scope, Admin.scope())
     # Filled in by handle_async/3. Nothing is loaded for the HTTP render: the
     # socket connects a moment later and asks again, so anything worked out
     # here was thrown away, and the template shows these parts as loading.
     |> assign(counters: nil, counters_at: nil, live: nil, sites: nil)
     |> assign(detail: nil, detail_at: nil)
     |> assign(:pending, MapSet.new())
     |> load_host()}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    scope = %{
      domain: blank_to_nil(params["domain"]),
      project: blank_to_nil(params["project"]),
      origins: origins_param(params["noip"]),
      sessions: sessions_param(params["nosess"]),
      channel: channel_param(params["channel"]),
      exclude_crawlers: params["nocrawl"] == "1"
    }

    # A different scope is a different set of numbers. Showing the previous
    # scope's under the new filter banner, even for a second, would be wrong
    # rather than late, so they go back to loading.
    socket =
      if scope == socket.assigns.scope do
        socket
      else
        assign(socket, scope: scope, counters: nil, live: nil, sites: nil, detail: nil)
      end

    {:noreply, load(socket, @parts)}
  end

  # A tab in the background asks for nothing: a refresh nobody can see is load
  # with no reader. It catches up when it is shown again; see "visibility".
  @impl true
  def handle_info(:tick, %{assigns: %{visible: false}} = socket), do: {:noreply, socket}

  def handle_info(:tick, socket) do
    tick = socket.assigns.tick + 1

    socket =
      socket
      |> assign(:tick, tick)
      |> sample_cpu(@counter_ms)
      |> load_host()

    # The live panel every tick, not every sixth: a figure about the last
    # thirty seconds is worthless if it is a minute old.
    {:noreply,
     if rem(tick, @detail_every) == 0 do
       socket |> refresh(@parts) |> assign(:system, Admin.system())
     else
       refresh(socket, [:live, :counters])
     end}
  end

  def handle_info(:prime_cpu, socket) do
    {:noreply, sample_cpu(socket, 1_000)}
  end

  @impl true
  def handle_event("open_account", %{"key" => key}, socket) do
    case key |> to_string() |> String.trim() do
      "" ->
        {:noreply, socket}

      key ->
        # Checked here rather than letting the dashboard bounce back, so a typo
        # says so on the page the reader is already looking at.
        case WebAnalytics.Sites.fetch_site_by_key(key) do
          nil -> {:noreply, put_flash(socket, :error, "No account with the ID #{key}.")}
          site -> {:noreply, push_navigate(socket, to: ~p"/admin/accounts/#{site.key}")}
        end
    end
  end

  # Bypasses the shared cache: someone pressing this wants numbers worked out
  # now, not the ones another tab got thirty seconds ago.
  def handle_event("refresh", _params, socket) do
    Cache.clear()

    {:noreply,
     socket
     |> load_host()
     |> load(@parts)
     |> assign(:system, Admin.system())
     |> put_flash(:info, "Refreshed.")}
  end

  # From the PageVisibility hook. Coming back into view catches up on
  # everything at once rather than waiting up to a minute for the tables; the
  # CPU reading restarts, because the interval since its last sample is
  # however long the tab was hidden rather than one tick.
  def handle_event("visibility", %{"visible" => true}, %{assigns: %{visible: false}} = socket) do
    {:noreply,
     socket
     |> assign(visible: true, cpu_sample: Host.cpu_sample())
     |> load_host()
     |> refresh(@parts)}
  end

  def handle_event("visibility", %{"visible" => visible}, socket) do
    {:noreply, assign(socket, :visible, visible == true)}
  end

  def handle_event("filter", params, socket) do
    scope = socket.assigns.scope

    next = %{
      "domain" => Map.get(params, "domain", scope.domain),
      "project" => Map.get(params, "project", scope.project)
    }

    {:noreply,
     push_patch(socket, to: ~p"/admin?#{Enum.reject(next, &(elem(&1, 1) in [nil, ""]))}")}
  end

  def handle_event("clear_filter", _params, socket) do
    # Keeps the tab and the crawler toggle: clearing a domain filter should not
    # also throw away which half of the traffic the reader was looking at.
    scope = %{
      Admin.scope()
      | channel: socket.assigns.scope[:channel],
        exclude_crawlers: socket.assigns.scope[:exclude_crawlers]
    }

    {:noreply, push_patch(socket, to: admin_path(scope, [], []))}
  end

  def handle_event("channel", %{"channel" => channel}, socket) do
    scope = %{socket.assigns.scope | channel: channel_param(channel)}

    {:noreply, push_patch(socket, to: admin_path(scope, scope.origins, scope.sessions))}
  end

  def handle_event("toggle_crawlers", _params, socket) do
    scope = %{socket.assigns.scope | exclude_crawlers: !socket.assigns.scope[:exclude_crawlers]}

    {:noreply, push_patch(socket, to: admin_path(scope, scope.origins, scope.sessions))}
  end

  # Unticking a row filters out that origin, not the one session: a single
  # session is not something a report can usefully exclude.
  def handle_event("toggle_origin", %{"origin" => origin}, socket) do
    current = Map.get(socket.assigns.scope, :origins, [])

    next =
      if origin in current, do: List.delete(current, origin), else: [origin | current]

    {:noreply,
     push_patch(socket, to: admin_path(socket.assigns.scope, next, socket.assigns.scope.sessions))}
  end

  def handle_event("clear_origins", _params, socket) do
    {:noreply,
     push_patch(socket, to: admin_path(socket.assigns.scope, [], socket.assigns.scope.sessions))}
  end

  # One row, one session — the origin filter is a different control.
  def handle_event("toggle_session", %{"session" => id}, socket) do
    current = Map.get(socket.assigns.scope, :sessions, [])
    id = String.to_integer(id)

    next = if id in current, do: List.delete(current, id), else: [id | current]

    {:noreply,
     push_patch(socket, to: admin_path(socket.assigns.scope, socket.assigns.scope.origins, next))}
  end

  def handle_event("clear_row_filters", _params, socket) do
    {:noreply, push_patch(socket, to: admin_path(socket.assigns.scope, [], []))}
  end

  def handle_event("site_window", %{"window" => window}, socket) do
    window = parse_window(window)

    # Re-queried rather than sorted client-side: the counts themselves are
    # per-window, so a different window is different numbers, not the same ones
    # in a different order.
    {:noreply, socket |> assign(:site_window, window) |> load([:sites])}
  end

  @impl true
  def handle_async(part, {:ok, {value, at}}, socket) do
    {:noreply, socket |> update(:pending, &MapSet.delete(&1, part)) |> put_part(part, value, at)}
  end

  # The previous numbers stay on screen; the next tick tries again.
  def handle_async(part, {:exit, reason}, socket) do
    Logger.warning("admin #{part} did not load: #{Exception.format_exit(reason)}")
    {:noreply, update(socket, :pending, &MapSet.delete(&1, part))}
  end

  defp admin_path(scope, origins, sessions) do
    query =
      [
        {"domain", scope.domain},
        {"project", scope.project},
        {"channel", scope[:channel]},
        {"nocrawl", if(scope[:exclude_crawlers], do: "1", else: nil)},
        {"noip", if(origins == [], do: nil, else: Enum.join(origins, ","))},
        {"nosess", if(sessions == [], do: nil, else: Enum.join(sessions, ","))}
      ]
      |> Enum.reject(&(elem(&1, 1) in [nil, ""]))

    ~p"/admin?#{query}"
  end

  # Hex hashes only; anything else in the parameter is a hand-edited URL and is
  # dropped rather than handed to the database.
  defp origins_param(nil), do: []

  defp origins_param(value) when is_binary(value) do
    value
    |> String.split(",", trim: true)
    |> Enum.map(&String.trim/1)
    |> Enum.filter(&Regex.match?(~r/\A[0-9a-f]{6,64}\z/, &1))
    |> Enum.uniq()
    |> Enum.take(50)
  end

  defp origins_param(_), do: []

  # Anything but the known channels means "all of them", so a hand-edited
  # parameter lands on the first tab rather than on an empty page.
  defp channel_param(value) when value in ["web", "ai", "bots"], do: value
  defp channel_param(_), do: nil

  defp channels, do: Admin.channels()

  def channel_tab_label(nil), do: "All"
  def channel_tab_label("web"), do: "Web"
  def channel_tab_label("ai"), do: "AI"
  def channel_tab_label("bots"), do: "Bots"

  defp sessions_param(nil), do: []

  defp sessions_param(value) when is_binary(value) do
    value
    |> String.split(",", trim: true)
    |> Enum.flat_map(fn part ->
      case Integer.parse(String.trim(part)) do
        {id, ""} when id > 0 -> [id]
        _ -> []
      end
    end)
    |> Enum.uniq()
    |> Enum.take(200)
  end

  defp sessions_param(_), do: []

  defp blank_to_nil(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp blank_to_nil(_), do: nil

  defp parse_window(value) do
    Enum.find(Admin.windows(), :day, &(to_string(&1) == value))
  end

  # Utilisation over the interval since the last sample, which is exactly the
  # window the reader is looking at rather than an average since boot.
  defp sample_cpu(socket, window_ms) do
    current = Host.cpu_sample()

    case Host.cpu_util(socket.assigns.cpu_sample, current) do
      nil ->
        assign(socket, :cpu_sample, current)

      util ->
        socket
        |> assign(:cpu_sample, current)
        |> assign(:cpu_util, util)
        |> assign(:cpu_window, div(window_ms, 1000))
    end
  end

  defp load_host(socket) do
    socket
    |> assign(:memory, Host.memory())
    |> assign(:load, Host.load_average())
    |> assign(:cpu_count, Host.cpu_count())
  end

  # Starts each part afresh. Used when the question changed — a new scope, a
  # new window, the refresh button — so a load already running for the old
  # question is superseded: start_async/3 keeps only the latest result.
  defp load(socket, parts) do
    if connected?(socket) do
      Enum.reduce(parts, socket, &start_part/2)
    else
      socket
    end
  end

  # The same, minus any part still loading. A tick that comes round while the
  # previous one's query is still running waits for it rather than queueing a
  # second copy behind it.
  defp refresh(socket, parts) do
    load(socket, Enum.reject(parts, &MapSet.member?(socket.assigns.pending, &1)))
  end

  defp start_part(part, socket) do
    scope = socket.assigns.scope
    window = socket.assigns.site_window

    socket
    |> update(:pending, &MapSet.put(&1, part))
    |> start_async(part, fn -> fetch(part, scope, window) end)
  end

  defp fetch(:live, scope, _window),
    do: Cache.fetch({:live, scope}, @live_ttl_ms, fn -> Admin.active_now(scope) end)

  defp fetch(:counters, scope, _window),
    do: Cache.fetch({:counters, scope}, @counters_ttl_ms, fn -> Admin.counters(scope) end)

  defp fetch(:sites, scope, window) do
    Cache.fetch({:sites, window, scope}, @detail_ttl_ms, fn ->
      Admin.sites(window, DateTime.utc_now(), scope)
    end)
  end

  defp fetch(:detail, scope, _window),
    do: Cache.fetch({:detail, scope}, @detail_ttl_ms, fn -> Admin.detail(scope) end)

  # The time shown beside counters and tables is when they were computed, not
  # when this tab received them: a number served from the cache says its age.
  defp put_part(socket, :live, value, _at), do: assign(socket, :live, value)

  defp put_part(socket, :counters, value, at),
    do: assign(socket, counters: value, counters_at: at)

  defp put_part(socket, :sites, value, _at), do: assign(socket, :sites, value)
  defp put_part(socket, :detail, value, at), do: assign(socket, detail: value, detail_at: at)

  # -- template helpers -----------------------------------------------------

  @doc "Thousands separators, because six-figure counts are unreadable without."
  def num(value) when is_integer(value) do
    value
    |> Integer.to_string()
    |> String.reverse()
    |> String.replace(~r/(\d{3})(?=\d)/, "\\1,")
    |> String.reverse()
  end

  def num(nil), do: "0"
  def num(value), do: to_string(value)

  @doc "A duration a person can read at a glance, not a millisecond count."
  def duration(nil), do: "—"
  def duration(ms) when ms < 1_000, do: "#{ms}ms"
  def duration(ms) when ms < 60_000, do: "#{Float.round(ms / 1_000, 1)}s"
  def duration(ms) when ms < 3_600_000, do: "#{div(ms, 60_000)}m"
  def duration(ms) when ms < 86_400_000, do: "#{div(ms, 3_600_000)}h"
  def duration(ms), do: "#{div(ms, 86_400_000)}d"

  @doc "Relative time, which is what \"is this thing still alive\" needs."
  def ago(nil), do: "never"

  def ago(%DateTime{} = at) do
    case DateTime.diff(DateTime.utc_now(), at) do
      s when s < 10 -> "just now"
      s when s < 60 -> "#{s}s ago"
      s when s < 3_600 -> "#{div(s, 60)}m ago"
      s when s < 86_400 -> "#{div(s, 3_600)}h ago"
      s -> "#{div(s, 86_400)}d ago"
    end
  end

  def ago(%NaiveDateTime{} = at), do: at |> DateTime.from_naive!("Etc/UTC") |> ago()

  @doc "How old a part of the page is, or that it has not arrived yet."
  def loaded_ago(nil), do: "loading…"
  def loaded_ago(at), do: ago(at)

  attr :what, :string, required: true

  # Stands in for a panel until its query comes back.
  defp loading(assigns) do
    ~H"""
    <section class="rounded-box border border-dashed border-base-300 px-5 py-4 text-sm text-base-content/50">
      Loading {@what}…
    </section>
    """
  end

  @doc "Scroll depth rounded to the nearest 10% — a live view doesn't need single-percent noise."
  def scroll_pct(nil), do: nil

  def scroll_pct(pct) when is_integer(pct),
    do: pct |> max(0) |> min(100) |> then(&(round(&1 / 10) * 10))

  @doc "A window's label, for the buttons and the column headings."
  def window_label(:hour), do: "1h"
  def window_label(:day), do: "24h"
  def window_label(:week), do: "7d"
  def window_label(:month), do: "30d"
  def window_label(:all), do: "All"

  @doc "Bytes as something a person reads, not a digit count."
  def bytes(nil), do: "—"
  def bytes(n) when n < 1024, do: "#{n} B"
  def bytes(n) when n < 1_048_576, do: "#{Float.round(n / 1024, 1)} KB"
  def bytes(n) when n < 1_073_741_824, do: "#{Float.round(n / 1_048_576, 1)} MB"
  def bytes(n), do: "#{Float.round(n / 1_073_741_824, 2)} GB"

  @doc """
  Green, amber or red for a percentage.

  A dashboard that colours everything the same makes the reader do the
  comparing, which is the one job the colour was there to do.
  """
  def level(nil), do: "text-base-content/40"
  def level(pct) when pct >= 90, do: "text-error"
  def level(pct) when pct >= 75, do: "text-warning"
  def level(_pct), do: "text-success"

  def bar_colour(nil), do: "bg-base-300"
  def bar_colour(pct) when pct >= 90, do: "bg-error"
  def bar_colour(pct) when pct >= 75, do: "bg-warning"
  def bar_colour(_pct), do: "bg-success"

  @doc "Bar height as a percentage of the tallest bar in the series."
  def bar_pct(_count, 0), do: 0
  def bar_pct(count, max), do: round(count / max * 100)

  def channel_label(nil), do: "web"
  def channel_label(channel), do: channel
end
