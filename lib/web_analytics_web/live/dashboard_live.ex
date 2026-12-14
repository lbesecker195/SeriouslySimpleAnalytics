defmodule WebAnalyticsWeb.DashboardLive do
  @moduledoc """
  The analytics dashboard.

  All view state lives in the query string, so any view — a range, a tab, the
  anomaly filter, a flow grouped by title — is a shareable URL rather than
  something the reader has to reconstruct by clicking.
  """
  use WebAnalyticsWeb, :live_view

  import WebAnalyticsWeb.DashboardComponents

  alias WebAnalytics.Admin.Cache
  alias WebAnalytics.Analytics
  alias WebAnalytics.Analytics.Anomaly
  alias WebAnalytics.Geo
  alias WebAnalytics.Ingest.Crawler
  alias WebAnalytics.Parallel
  alias WebAnalytics.Sites

  @tabs ~w(live overview users pages events metrics flow locations clicks forms sessions anomalies crawlers coverage heatmap)

  # For the tab bar only — @tabs above stays the flat list everything else
  # (validation, event handling) matches against. Fifteen tabs in one row had
  # no way to scan; grouping by what they're about does, without changing what
  # a tab is or how navigating to one works.
  @tab_groups [
    {nil, ~w(live overview)},
    {"Audience", ~w(users locations sessions)},
    {"Content", ~w(pages flow heatmap)},
    {"Engagement", ~w(events clicks forms)},
    {"Quality", ~w(metrics anomalies crawlers coverage)}
  ]
  @click_groups ~w(name id class text selector tag)
  @location_levels ~w(country region county city)
  @flow_modes ~w(pages events)
  @heat_devices ~w(desktop mobile tablet)
  @refresh_ms 5_000

  # The refresh backs off on a site whose queries are slow: the next one waits
  # ten times as long as the last took, so an open tab keeps the database busy
  # at most a tenth of the time. A small site still refreshes every five
  # seconds. One with half a million sessions in range used to start the next
  # refresh before the last had finished — :timer.send_interval kept queueing
  # them — so the tab ran queries back to back for as long as it was open.
  @refresh_cost_factor 10
  @max_refresh_ms 300_000

  # The live tab gets its own clock. The general refresh is for a page whose
  # numbers move slowly; this one is a question about the last thirty seconds,
  # and it runs on its own interval so it neither waits on that refresh nor
  # makes every other tab pay for a query it does not show.
  @live_ms 10_000

  # How long a shared base-data result stays good for a second tab asking
  # about the same site. Matches the smallest refresh interval, so a tab on
  # its own timer never sees a number staler than it would have computed
  # itself.
  @shared_cache_ttl_ms @refresh_ms

  @impl true
  def mount(params, _session, socket) do
    # The tracker beacons every second, so the dashboard refreshes on its own
    # rather than making the reader reload to see a visit in progress. The
    # general refresh is scheduled by timed_load/1 after each load, so that it
    # can back off; the live tab's clock is a fixed interval.
    if connected?(socket) do
      :timer.send_interval(@live_ms, self(), :live_tick)
    end

    socket = assign(socket, visible: true, refresh_timer: nil)

    case socket.assigns.live_action do
      :admin -> mount_admin(params, socket)
      _ -> mount_own(socket)
    end
  end

  defp mount_own(socket) do
    user = socket.assigns.current_scope.user

    # Creating the first site here means a new account never lands on an empty
    # page asking it to make something before it can see its own ID.
    sites = Sites.ensure_site_for_user!(user)

    {:ok,
     socket
     |> assign(:sites, sites)
     |> assign(:page_title, "Analytics")
     |> assign(:viewing_as_admin, false)
     |> assign(:owner, nil)
     |> assign(:own_account, true)}
  end

  # The admin drill-down is its own live_action on its own route, rather than a
  # "may this user see other people's sites?" branch inside the ordinary one.
  # The route sits behind :require_admin, so the ownership rule on the normal
  # dashboard stays exactly as strict as it reads — there is no path through it
  # that returns a site the signed-in user does not own.
  defp mount_admin(%{"key" => key}, socket) do
    case Sites.fetch_site_by_key(key) do
      nil ->
        {:ok,
         socket
         |> put_flash(:error, "No account with the ID #{key}.")
         |> push_navigate(to: ~p"/admin")}

      site ->
        {:ok,
         socket
         |> assign(:sites, [site])
         |> assign(:page_title, "#{site.name} — admin")
         |> assign(:viewing_as_admin, true)
         |> assign(:owner, owner_email(site))
         # An admin opening their own account through this route should not be
         # told it belongs to somebody else. A banner that is wrong about whose
         # data this is undermines the one job it has.
         |> assign(:own_account, site.user_id == socket.assigns.current_scope.user.id)}
    end
  end

  defp owner_email(%{user_id: nil}), do: nil

  defp owner_email(%{user_id: user_id}) do
    case WebAnalytics.Accounts.get_user(user_id) do
      nil -> nil
      user -> user.email
    end
  end

  @impl true
  def handle_params(params, _uri, socket) do
    site = resolve_site(socket.assigns.sites, params["site"])

    socket =
      socket
      |> assign(:site, site)
      |> assign(:tab, tab(params["tab"]))
      |> assign(:click_group, click_group(params["clicks"]))
      |> assign(:location_level, location_level(params["loc"]))
      |> assign(:selected_page, params["page"])
      |> assign(:selected_event, params["event"])
      |> assign(:heat_session, heat_session(params["hsession"]))
      |> assign(:heat_device, heat_device(params["hdevice"]))
      |> assign(:flow_mode, flow_mode(params["flow"]))
      |> assign(:metric, blank_to_nil(params["metric"]))
      |> assign(:grain, grain(params["grain"], params["range"]))
      |> assign(:user_sort, user_sort(params["usort"]))
      |> assign(:project, blank_to_nil(params["project"]))
      |> assign(:anomaly_labels, Anomaly.labels())
      |> assign(:crawler_labels, Crawler.labels())
      # DB-IP's Lite database is CC BY 4.0, which requires attribution wherever
      # its data is shown. Surfacing it here keeps a default deployment
      # compliant without the operator having to know that.
      |> assign(:geoip_loaded?, Geo.Database.loaded?())
      |> assign(:filters, build_filters(site, params))
      |> assign_new(:live, fn -> nil end)

    # Nothing is loaded for the HTTP render. The socket connects a moment
    # later and runs handle_params again, so every query here was run twice
    # per page view and the first answer thrown away — on a large site that
    # was seconds of database time before the page even reached the browser.
    socket =
      if connected?(socket) do
        socket |> timed_load() |> load_controls()
      else
        socket |> assign(:data, %{}) |> assign(dwell: [], origins: [])
      end

    # Loaded on arrival as well as on the interval, so opening the tab shows
    # numbers rather than ten seconds of nothing.
    {:noreply,
     if(socket.assigns.tab == "live" and not is_nil(site) and connected?(socket),
       do: assign_live(socket),
       else: socket
     )}
  end

  # A hidden tab lets the refresh lapse; "visibility" restarts it.
  @impl true
  def handle_info(:refresh, %{assigns: %{visible: false}} = socket),
    do: {:noreply, assign(socket, :refresh_timer, nil)}

  def handle_info(:refresh, socket), do: {:noreply, timed_load(socket)}

  # Only while the tab is open and in view: a timer that queries for a panel
  # nobody is looking at is load with no reader.
  def handle_info(:live_tick, %{assigns: %{tab: "live", site: site, visible: true}} = socket)
      when not is_nil(site) do
    {:noreply, assign_live(socket)}
  end

  def handle_info(:live_tick, socket), do: {:noreply, socket}

  # From the PageVisibility hook. Coming back into view loads at once, which
  # also restarts the refresh that lapsed while the tab was hidden.
  @impl true
  def handle_event("visibility", %{"visible" => true}, %{assigns: %{visible: false}} = socket) do
    socket = assign(socket, :visible, true)

    socket =
      if socket.assigns.tab == "live" and not is_nil(socket.assigns.site),
        do: assign_live(socket),
        else: socket

    {:noreply, timed_load(socket)}
  end

  def handle_event("visibility", %{"visible" => visible}, socket) do
    {:noreply, assign(socket, :visible, visible == true)}
  end

  # Both handles come from one input event, so a drag of either sends the pair
  # and the server never has to guess which one moved.
  def handle_event("dwell_range", %{"dmin" => min, "dmax" => max}, socket) do
    {:noreply, push_patch(socket, to: path_for(socket, %{"dmin" => min, "dmax" => max}))}
  end

  def handle_event("select_metric", %{"metric" => metric}, socket) do
    {:noreply, push_patch(socket, to: path_for(socket, %{"metric" => metric}))}
  end

  def handle_event("grain", %{"grain" => grain}, socket) do
    {:noreply, push_patch(socket, to: path_for(socket, %{"grain" => grain}))}
  end

  def handle_event("reset_dwell", _params, socket) do
    {:noreply, push_patch(socket, to: path_for(socket, %{"dmin" => nil, "dmax" => nil}))}
  end

  # A toggle rather than two events: the same row both adds and removes, and
  # the list it is toggling against is the one already in the URL.
  def handle_event("toggle_origin", %{"origin" => origin}, socket) do
    current = socket.assigns.filters.exclude_origins

    next =
      if origin in current,
        do: List.delete(current, origin),
        else: [origin | current]

    {:noreply,
     push_patch(socket,
       to: path_for(socket, %{"noip" => if(next == [], do: nil, else: Enum.join(next, ","))})
     )}
  end

  def handle_event("exclude_suggested_origins", _params, socket) do
    suggested =
      socket.assigns.origins
      |> Enum.filter(& &1.suggested)
      |> Enum.map(& &1.ip_hash)

    combined = Enum.uniq(socket.assigns.filters.exclude_origins ++ suggested)

    {:noreply,
     push_patch(socket,
       to:
         path_for(socket, %{"noip" => if(combined == [], do: nil, else: Enum.join(combined, ","))})
     )}
  end

  def handle_event("clear_origins", _params, socket) do
    {:noreply, push_patch(socket, to: path_for(socket, %{"noip" => nil}))}
  end

  # One row, one session. The origin filter is a different control with a
  # different scope, and it lives in the Origins panel.
  def handle_event("toggle_session", %{"session" => id}, socket) do
    current = socket.assigns.filters.exclude_sessions
    id = String.to_integer(id)

    next =
      if id in current, do: List.delete(current, id), else: [id | current]

    {:noreply,
     push_patch(socket,
       to: path_for(socket, %{"nosess" => if(next == [], do: nil, else: Enum.join(next, ","))})
     )}
  end

  # The one obvious way back: clears both kinds of exclusion, because a reader
  # looking at a filtered table wants the table back, not a lesson in which
  # control did it.
  def handle_event("clear_row_filters", _params, socket) do
    {:noreply, push_patch(socket, to: path_for(socket, %{"nosess" => nil, "noip" => nil}))}
  end

  @impl true
  def handle_event("navigate", params, socket) do
    {:noreply, push_patch(socket, to: path_for(socket, params))}
  end

  def handle_event("toggle_anomalies", _params, socket) do
    next = if socket.assigns.filters.exclude_anomalies, do: "include", else: "exclude"
    {:noreply, push_patch(socket, to: path_for(socket, %{"anomalies" => next}))}
  end

  def handle_event("toggle_crawlers", _params, socket) do
    next = if socket.assigns.filters.exclude_crawlers, do: "include", else: "exclude"
    {:noreply, push_patch(socket, to: path_for(socket, %{"crawlers" => next}))}
  end

  def handle_event("select_page", %{"page" => page}, socket) do
    {:noreply, push_patch(socket, to: path_for(socket, %{"page" => page, "tab" => "flow"}))}
  end

  def handle_event("select_event", %{"event" => name}, socket) do
    {:noreply, push_patch(socket, to: path_for(socket, %{"event" => name, "tab" => "events"}))}
  end

  def handle_event("select_domain", %{"domain" => domain}, socket) do
    # Toggles: clicking the domain you are already filtered to clears it, which
    # is what a reader expects from a row that is visibly highlighted.
    next = if socket.assigns.filters.host == domain, do: nil, else: domain
    {:noreply, push_patch(socket, to: path_for(socket, %{"domain" => next}))}
  end

  def handle_event("select_project", %{"project" => project}, socket) do
    next = if socket.assigns.filters.project == project, do: nil, else: project
    {:noreply, push_patch(socket, to: path_for(socket, %{"project" => next}))}
  end

  # Toggles like the domain and project rows: the chip on a row that is already
  # the selected user is how a reader gets back to everyone.
  def handle_event("select_user", %{"user" => user}, socket) do
    next = if socket.assigns.filters.user == user, do: nil, else: user
    {:noreply, push_patch(socket, to: path_for(socket, %{"user" => next}))}
  end

  def handle_event("clear_user", _params, socket) do
    {:noreply, push_patch(socket, to: path_for(socket, %{"user" => nil}))}
  end

  def handle_event("clear_event", _params, socket) do
    {:noreply, push_patch(socket, to: path_for(socket, %{"event" => nil}))}
  end

  def handle_event("clear_page", _params, socket) do
    {:noreply, push_patch(socket, to: path_for(socket, %{"page" => nil}))}
  end

  # Clears the session and device narrowing too: a session or device picked
  # for the previous page almost never matches the new one, and a heatmap
  # silently empty because of a stale filter reads as broken rather than as
  # "pick a session again".
  def handle_event("select_heat_page", %{"page" => page}, socket) do
    {:noreply,
     push_patch(socket,
       to:
         path_for(socket, %{
           "page" => page,
           "tab" => "heatmap",
           "hsession" => nil,
           "hdevice" => nil
         })
     )}
  end

  # A toggle, like select_domain/select_user: the row for the session already
  # narrowed to is how a reader gets back to everyone on the page.
  def handle_event("select_heat_session", %{"session" => id}, socket) do
    id = String.to_integer(id)
    next = if socket.assigns.heat_session == id, do: nil, else: id
    {:noreply, push_patch(socket, to: path_for(socket, %{"hsession" => next}))}
  end

  def handle_event("clear_heat_session", _params, socket) do
    {:noreply, push_patch(socket, to: path_for(socket, %{"hsession" => nil}))}
  end

  # A toggle, like select_heat_session, and clears the session narrowing for
  # the same reason select_heat_page does: a session picked under one device
  # filter is not guaranteed to match the next one.
  def handle_event("select_heat_device", %{"device" => device}, socket) do
    next = if socket.assigns.heat_device == device, do: nil, else: device
    {:noreply, push_patch(socket, to: path_for(socket, %{"hdevice" => next, "hsession" => nil}))}
  end

  def handle_event("clear_heat_device", _params, socket) do
    {:noreply, push_patch(socket, to: path_for(socket, %{"hdevice" => nil}))}
  end

  # -- state ---------------------------------------------------------------

  defp resolve_site([], _key), do: nil
  defp resolve_site([site | _], nil), do: site

  defp resolve_site(sites, key) do
    Enum.find(sites, List.first(sites), &(&1.key == key))
  end

  defp tab(value) when value in @tabs, do: value
  defp tab(_), do: "overview"

  defp heat_session(value) when is_binary(value) do
    case Integer.parse(value) do
      {id, ""} when id > 0 -> id
      _ -> nil
    end
  end

  defp heat_session(_), do: nil

  defp heat_device(value) when value in @heat_devices, do: value
  defp heat_device(_), do: nil

  defp click_group(value) when value in @click_groups, do: String.to_existing_atom(value)
  defp click_group(_), do: :name

  defp user_sort(value) do
    Enum.find(Analytics.user_sorts(), :recent, &(Atom.to_string(&1) == value))
  end

  defp flow_mode(value) when value in @flow_modes, do: value
  defp flow_mode(_), do: "pages"

  defp location_level(value) when value in @location_levels, do: String.to_existing_atom(value)
  defp location_level(_), do: :country

  defp blank_to_nil(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp blank_to_nil(_), do: nil

  defp build_filters(nil, _params), do: nil

  defp build_filters(site, params) do
    Analytics.filters(site.id, %{
      range: range(params["range"]),
      exclude_anomalies: params["anomalies"] != "include",
      exclude_crawlers: params["crawlers"] != "include",
      project: blank_to_nil(params["project"]),
      host: blank_to_nil(params["domain"]),
      user: blank_to_nil(params["user"]),
      dwell_min: params["dmin"] || 0,
      dwell_max: params["dmax"] || last_dwell_bucket(),
      exclude_origins: origins_param(params["noip"]),
      exclude_sessions: sessions_param(params["nosess"]),
      group_by: if(params["group"] == "title", do: :title, else: :path)
    })
  end

  defp range(value) do
    if value in Analytics.ranges(), do: value, else: "7d"
  end

  defp last_dwell_bucket, do: length(Analytics.dwell_bucket_labels()) - 1

  # Hourly for the short ranges and daily for the long ones, unless the reader
  # has chosen: a month in hourly bars is seven hundred slivers, and a day in
  # daily bars is one.
  defp grain(value, _range) when value in ["hour", "day"], do: String.to_existing_atom(value)
  defp grain(_value, range) when range in ["1h", "24h"], do: :hour
  defp grain(_value, _range), do: :day

  # Dropped from the URL at the range's own default, like every other control
  # here: a shared link carrying each default is longer and says less.
  defp grain_param(%{assigns: %{grain: grain, filters: %{range: range}}}) do
    if grain == grain(nil, range), do: nil, else: Atom.to_string(grain)
  end

  defp grain_param(_socket), do: nil

  # Hex hashes, so anything else in the parameter is somebody editing the URL
  # by hand and is dropped rather than sent to the database.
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

  # Sifted to digits here and cast to integers by Analytics.filters/2, so a
  # hand-edited URL cannot put a string where the query wants a bigint.
  defp sessions_param(nil), do: []

  defp sessions_param(value) when is_binary(value) do
    value
    |> String.split(",", trim: true)
    |> Enum.map(&String.trim/1)
    |> Enum.filter(&Regex.match?(~r/\A[0-9]{1,19}\z/, &1))
    |> Enum.uniq()
    |> Enum.take(200)
  end

  defp sessions_param(_), do: []

  defp list_param(socket, key) do
    case socket.assigns.filters && Map.get(socket.assigns.filters, key) do
      nil -> nil
      [] -> nil
      values -> Enum.join(values, ",")
    end
  end

  # Dropped from the URL when it is at the stop, so a default view does not
  # carry a range that excludes nothing.
  defp dwell_param(socket, key, default) do
    case socket.assigns.filters && Map.get(socket.assigns.filters, key) do
      nil -> nil
      ^default -> nil
      value -> to_string(value)
    end
  end

  # Keeps every control additive: changing the range preserves the tab, the
  # grouping and the filter state instead of resetting them.
  defp path_for(socket, changes) do
    current = %{
      "site" => socket.assigns.site && socket.assigns.site.key,
      "range" => socket.assigns.filters && socket.assigns.filters.range,
      "anomalies" =>
        if(socket.assigns.filters && socket.assigns.filters.exclude_anomalies,
          do: "exclude",
          else: "include"
        ),
      "group" =>
        if(socket.assigns.filters && socket.assigns.filters.group_by == :title,
          do: "title",
          else: "path"
        ),
      "crawlers" =>
        if(socket.assigns.filters && socket.assigns.filters.exclude_crawlers,
          do: "exclude",
          else: "include"
        ),
      "tab" => socket.assigns.tab,
      "clicks" => to_string(socket.assigns.click_group),
      "loc" => to_string(socket.assigns.location_level),
      "project" => socket.assigns.filters && socket.assigns.filters.project,
      "page" => socket.assigns.selected_page,
      "event" => socket.assigns.selected_event,
      "hsession" => socket.assigns[:heat_session] && to_string(socket.assigns.heat_session),
      "hdevice" => socket.assigns[:heat_device],
      # Omitted at its default, like every other control: a shared URL carrying
      # each default is longer and says less.
      "flow" => if(socket.assigns.flow_mode == "pages", do: nil, else: "events"),
      "domain" => socket.assigns.filters && socket.assigns.filters.host,
      "dmin" => dwell_param(socket, :dwell_min, 0),
      "dmax" => dwell_param(socket, :dwell_max, last_dwell_bucket()),
      "noip" => list_param(socket, :exclude_origins),
      "nosess" => list_param(socket, :exclude_sessions),
      "metric" => socket.assigns[:metric],
      "grain" => grain_param(socket),
      "user" => socket.assigns.filters && socket.assigns.filters.user,
      "usort" =>
        if(socket.assigns[:user_sort] in [nil, :recent],
          do: nil,
          else: to_string(socket.assigns.user_sort)
        )
    }

    query =
      current
      |> Map.merge(changes)
      |> Enum.reject(fn {_key, value} -> is_nil(value) or value == "" end)
      |> Enum.sort()

    if socket.assigns[:viewing_as_admin] do
      ~p"/admin/accounts/#{socket.assigns.site.key}?#{query}"
    else
      ~p"/dashboard?#{query}"
    end
  end

  # -- loading -------------------------------------------------------------

  # Loads, then schedules the next refresh from how long this one took. Any
  # refresh already scheduled is replaced, so a tab change or a filter does
  # not leave a second timer running beside the first.
  defp timed_load(socket) do
    started = System.monotonic_time(:millisecond)
    socket = load(socket)
    elapsed = System.monotonic_time(:millisecond) - started

    if timer = socket.assigns.refresh_timer, do: Process.cancel_timer(timer)

    delay = (elapsed * @refresh_cost_factor) |> max(@refresh_ms) |> min(@max_refresh_ms)
    assign(socket, :refresh_timer, Process.send_after(self(), :refresh, delay))
  end

  defp load(%{assigns: %{site: nil}} = socket), do: assign(socket, :data, %{})

  defp load(socket) do
    filters = socket.assigns.filters

    # These five run on every tab, however many are open on the same site, so
    # they are worth sharing between them. Each is cached for one refresh
    # cycle: a second tab asking within that window gets the answer the first
    # tab already paid for instead of running the query again.
    base_jobs = [
      overview: fn -> cached({:overview, filters}, fn -> Analytics.overview(filters) end) end,
      projects: fn -> cached({:projects, filters}, fn -> Analytics.projects(filters) end) end,
      domains: fn -> cached({:domains, filters}, fn -> Analytics.domains(filters) end) end,
      channels: fn -> cached({:channels, filters}, fn -> Analytics.channels(filters) end) end,
      # For the banner every tab shows while narrowed to one user. Only then:
      # unfiltered, there is no one to profile and no query to run.
      user_profile: fn ->
        cached({:user_profile, filters}, fn -> Analytics.user_profile(filters) end)
      end
    ]

    data = parallel(base_jobs ++ tab_jobs(socket.assigns.tab, filters, socket.assigns))
    assign(socket, :data, data)
  end

  defp tab_jobs("overview", filters, _assigns) do
    [
      timeseries: fn -> Analytics.timeseries(filters) end,
      pages: fn -> Analytics.pages(filters, 8) end,
      referrers: fn -> Analytics.session_breakdown(filters, :referrer_host, 8) end,
      browsers: fn -> Analytics.session_breakdown(filters, :browser, 6) end,
      devices: fn -> Analytics.session_breakdown(filters, :device_type, 4) end,
      anomalies: fn -> Analytics.anomaly_breakdown(filters) end
    ]
  end

  # Everyone identified, or — narrowed to one user — what that user did: their
  # events as a timeline, what they did most, and the numbers they reported.
  defp tab_jobs("users", %{user: user} = filters, _assigns) when is_binary(user) do
    [
      recent_events: fn -> Analytics.recent_events(filters, 60) end,
      events: fn -> Analytics.events(filters, 12) end,
      metrics: fn -> Analytics.metrics(filters) end,
      sessions: fn -> Analytics.recent_sessions(filters, 20) end
    ]
  end

  defp tab_jobs("users", filters, assigns) do
    [users: fn -> Analytics.users(filters, 100, assigns.user_sort) end]
  end

  defp tab_jobs("pages", filters, _assigns) do
    [
      pages: fn -> Analytics.pages(filters, 50) end,
      scroll: fn -> Analytics.scroll_distribution(filters) end,
      entries: fn -> Analytics.entries(filters) end,
      exits: fn -> Analytics.exits(filters) end
    ]
  end

  defp tab_jobs("locations", filters, assigns) do
    [
      coverage: fn -> Analytics.geo_coverage(filters) end,
      locations: fn -> Analytics.locations(filters, assigns.location_level, 50) end,
      countries: fn -> Analytics.locations(filters, :country, 10) end,
      cities: fn -> Analytics.locations(filters, :city, 10) end
    ]
  end

  # `events` is pulled up front because `selected` is derived from it — a name
  # that no longer appears in the range would otherwise show an empty
  # breakdown next to a populated list, which reads as a bug rather than as a
  # stale link. The three keys that depend on `selected` still run
  # concurrently with each other and with every other tab's jobs.
  defp tab_jobs("events", filters, assigns) do
    events = Analytics.events(filters, 50)

    selected =
      assigns.selected_event && Enum.find(events, &(&1.name == assigns.selected_event))

    [
      events: fn -> events end,
      recent_events: fn -> Analytics.recent_events(filters, 40) end,
      selected_event: fn -> selected end,
      event_attributes: fn -> selected && Analytics.event_attributes(filters, selected.name) end,
      event_series: fn -> selected && Analytics.event_timeseries(filters, selected.name) end
    ]
  end

  defp tab_jobs("flow", filters, %{flow_mode: "events"} = assigns) do
    [
      event_flow: fn -> Analytics.event_flow(filters, 18) end,
      event_entries: fn -> Analytics.event_entries(filters) end,
      event_exits: fn -> Analytics.event_exits(filters) end,
      events: fn -> Analytics.events(filters, 30) end,
      sequences: fn ->
        assigns.selected_event && Analytics.event_sequences(filters, assigns.selected_event, 8)
      end
    ]
  end

  defp tab_jobs("flow", filters, assigns) do
    [
      flow: fn -> Analytics.flow(filters, 18) end,
      journeys: fn -> Analytics.journeys(filters, 12) end,
      flow_coverage: fn -> Analytics.flow_coverage(filters, 18) end,
      entries: fn -> Analytics.entries(filters) end,
      exits: fn -> Analytics.exits(filters) end,
      navigation: fn ->
        assigns.selected_page && Analytics.navigation_summary(filters, assigns.selected_page)
      end,
      pages: fn -> Analytics.pages(filters, 20) end
    ]
  end

  defp tab_jobs("clicks", filters, assigns) do
    [
      clicks: fn -> Analytics.clicks(filters, assigns.click_group, 30) end,
      # The same clicks under four labellings, side by side, computed
      # concurrently rather than one after another: a page with no ids or no
      # classes used to pay for three empty lists one at a time.
      click_breakdowns: fn ->
        parallel(
          Enum.map([:name, :id, :class, :selector], fn group ->
            {group, fn -> Analytics.clicks(filters, group, 8) end}
          end)
        )
      end,
      outbound: fn -> Analytics.outbound_links(filters, 20) end,
      click_types: fn -> Analytics.click_types(filters) end
    ]
  end

  defp tab_jobs("forms", filters, _assigns) do
    [
      form_summary: fn -> Analytics.form_summary(filters) end,
      recent_forms: fn -> Analytics.recent_forms(filters, 20) end
    ]
  end

  defp tab_jobs("sessions", filters, _assigns) do
    [
      sessions: fn -> Analytics.recent_sessions(filters, 60) end,
      anomalies: fn -> Analytics.anomaly_breakdown(filters) end
    ]
  end

  # `metrics` is pulled up front because `selected_metric` — the chosen key if
  # it still has numbers in this range, otherwise the one reported most — is
  # derived from it. A stale ?metric= from a shared link should land on
  # something rather than on an empty chart naming a key that is not there.
  defp tab_jobs("metrics", filters, assigns) do
    metrics = Analytics.metrics(filters)
    selected = Enum.find(metrics, &(&1.key == assigns.metric)) || List.first(metrics)

    [
      metrics: fn -> metrics end,
      selected_metric: fn -> selected end,
      metric_series: fn ->
        selected && Analytics.metric_series(filters, selected.key, granularity: assigns.grain)
      end
    ]
  end

  defp tab_jobs("anomalies", filters, _assigns) do
    [
      anomalies: fn -> Analytics.anomaly_breakdown(filters) end,
      anomaly_explanations: fn -> Anomaly.explanations() end,
      dwell: fn -> Analytics.dwell_distribution(filters) end,
      anomalous_sessions: fn -> Analytics.anomalous_sessions(filters) end
    ]
  end

  defp tab_jobs("crawlers", filters, _assigns) do
    [
      crawler_overview: fn -> Analytics.crawler_overview(filters) end,
      crawlers_by_name: fn -> Analytics.crawlers_by_name(filters) end,
      crawlers_by_kind: fn -> Analytics.crawlers_by_kind(filters) end,
      crawler_pages: fn -> Analytics.crawler_pages(filters) end,
      recent_crawlers: fn -> Analytics.recent_crawlers(filters) end
    ]
  end

  defp tab_jobs("coverage", filters, _assigns) do
    [
      tag_coverage: fn -> Analytics.tag_coverage(filters) end,
      untagged_pages: fn -> Analytics.untagged_pages(filters) end,
      untagged_clients: fn -> Analytics.untagged_clients(filters) end
    ]
  end

  # `heatmap_pages` and the `path` derived from it are pulled up front because
  # five of the six remaining keys depend on `path`; those five still run
  # concurrently with each other.
  defp tab_jobs("heatmap", filters, assigns) do
    pages = Analytics.heatmap_pages(filters, 50)
    path = assigns.selected_page || (pages != [] && List.first(pages).path)

    [
      heat_pages: fn -> pages end,
      heat_path: fn -> path end,
      heat_dimensions: fn -> path && Analytics.page_dimensions(filters, path) end,
      heat_devices: fn -> path && Analytics.heatmap_devices(filters, path) end,
      heat_sessions: fn ->
        path && Analytics.sessions_for_page(filters, path, 40, assigns.heat_device)
      end,
      cursor_heat: fn ->
        path &&
          Analytics.cursor_heatmap(filters, path, assigns.heat_session, assigns.heat_device)
      end,
      click_heat: fn ->
        path && Analytics.click_heatmap(filters, path, assigns.heat_session, assigns.heat_device)
      end
    ]
  end

  # Loaded by assign_live/1 on its own interval rather than here, so the five
  # second refresh does not run it too.
  defp tab_jobs("live", _filters, _assigns), do: []

  defp tab_jobs(_tab, _filters, _assigns), do: []

  defp parallel(jobs), do: Parallel.run(jobs)

  defp cached(key, fun) do
    {value, _computed_at} = Cache.fetch(key, @shared_cache_ttl_ms, fun)
    value
  end

  # The filter bar's own data, kept out of the five second refresh.
  #
  # These two feed controls rather than metrics: the session-length chart and
  # the origins list. Rebuilding them on the timer re-rendered the filter bar
  # every five seconds, which snapped the Origins panel shut while it was open
  # and fought a slider being dragged — the page looked like it was reloading
  # itself. They change when the range or a filter changes, which is exactly
  # when handle_params runs, so that is when they are loaded.
  defp load_controls(%{assigns: %{filters: nil}} = socket) do
    socket |> assign(:dwell, []) |> assign(:origins, [])
  end

  defp load_controls(socket) do
    filters = socket.assigns.filters

    data =
      parallel(
        dwell: fn -> Analytics.dwell_distribution(filters) end,
        origins: fn -> Analytics.origins(filters) end
      )

    socket
    |> assign(:dwell, data.dwell)
    |> assign(:origins, data.origins)
  end

  defp assign_live(socket) do
    assign(socket, :live, Analytics.active_now(socket.assigns.filters))
  end

  # -- template helpers ----------------------------------------------------

  defp tab_groups, do: @tab_groups
  defp click_groups, do: @click_groups
  defp location_levels, do: @location_levels

  defp base_url, do: url(~p"/") |> String.trim_trailing("/")

  @doc """
  The line to hand a coding agent, naming this account.

  Called from GettingStartedLive, which is where the instructions live now. It
  stays here because the account-id variant of the prompt belongs beside the
  dashboard's own idea of a site, and moving it would leave two nearly
  identical prompts in two modules.
  """
  def agent_prompt(site, endpoint) do
    """
    Read #{endpoint}/llms.txt and instrument this project with
    SeriouslySimpleAnalytics. Use account id #{site.key} and set project to this
    tool's name. Report at least: first run, run started/completed with an
    outcome, each tool call, and errors by kind. Reuse one sid for the whole run.
    Never send credentials, prompts or completions. Update our llms.txt with the
    instructed changes.
    """
    |> String.trim()
  end
end
