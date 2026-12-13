defmodule WebAnalytics.Admin do
  @moduledoc """
  Cross-account queries for the operator's dashboard.

  Everything here deliberately ignores site ownership: this is the view of the
  whole deployment, which is exactly why it sits behind an admin flag that only
  a shell command can grant.

  The functions are split by how expensive they are rather than by subject.
  `counters/2` and `active_now/2` are one pass over each table; `detail/2` and
  `sites/3` walk the tables properly and are refreshed far less often. None of
  them is cheap on a deployment with a busy site — no index can serve "every
  site at once" — so the page asks for them through `WebAnalytics.Admin.Cache`,
  which runs each one once for every tab looking at it.
  """

  import Ecto.Query, warn: false

  alias WebAnalytics.Accounts.User
  alias WebAnalytics.Ingest.Collector
  alias WebAnalytics.Repo
  alias WebAnalytics.Sites.Site
  alias WebAnalytics.Tracking.Event
  alias WebAnalytics.Tracking.FormCapture
  alias WebAnalytics.Tracking.Pageview
  alias WebAnalytics.Tracking.Session

  @doc """
  An empty scope: everything on the deployment.

  A scope narrows the traffic panels to one domain or one project. The
  deployment-wide facts — how many users exist, how much disk Postgres is using
  — are not narrowed by it, because they do not vary by domain, and the page
  hides them rather than showing a global number beside nine scoped ones.
  """
  def scope,
    do: %{
      domain: nil,
      project: nil,
      origins: [],
      sessions: [],
      channel: nil,
      exclude_crawlers: false
    }

  @doc "The channels the admin page can be narrowed to, in tab order."
  def channels, do: [nil, "web", "ai", "bots"]

  @doc "Whether anything is narrowing the view."
  # The channel is deliberately not counted. It is a tab rather than a filter,
  # and a "you are looking at a filtered view" banner on every tab but the
  # first would be noise that teaches the reader to ignore the banner.
  def scoped?(%{domain: nil, project: nil} = scope),
    do: Map.get(scope, :origins, []) != [] or Map.get(scope, :sessions, []) != []

  def scoped?(_scope), do: true

  # Session-derived queries take the scope directly.
  defp scoped_sessions(scope) do
    from(s in Session, as: :session) |> apply_scope(scope)
  end

  # Pageviews and events reach it through their session — but only when the
  # scope actually filters on a session column. Every pageview and event has a
  # session (session_id is NOT NULL and a foreign key), so the join on its own
  # removes nothing; what it costs is hashing every session on the deployment
  # for each count, and the unscoped page is the one that runs most often.
  defp scoped_pageviews(scope) do
    if session_scoped?(scope) do
      from(p in Pageview, join: s in assoc(p, :session), as: :session) |> apply_scope(scope)
    else
      from(p in Pageview)
    end
  end

  defp scoped_events(scope) do
    if session_scoped?(scope) do
      from(e in Event, join: s in assoc(e, :session), as: :session) |> apply_scope(scope)
    else
      from(e in Event)
    end
  end

  defp session_scoped?(scope),
    do:
      scoped?(scope) or scope[:channel] in ["web", "ai", "bots"] or
        Map.get(scope, :exclude_crawlers, false)

  defp apply_scope(query, scope) do
    query
    # Spelled out rather than left to `not in`, which yields NULL against a
    # null hash and would drop every session that arrived without one.
    |> then(fn q ->
      case Map.get(scope, :origins, []) do
        [] -> q
        origins -> where(q, [session: s], is_nil(s.ip_hash) or s.ip_hash not in ^origins)
      end
    end)
    |> then(fn q ->
      case Map.get(scope, :sessions, []) do
        [] -> q
        ids -> where(q, [session: s], s.id not in ^ids)
      end
    end)
    |> then(fn q ->
      case scope[:domain] do
        nil -> q
        domain -> where(q, [session: s], s.host == ^domain)
      end
    end)
    |> then(fn q ->
      case scope[:project] do
        nil -> q
        project -> where(q, [session: s], s.project == ^project)
      end
    end)
    # A session recorded before the column existed has a null channel and is
    # web traffic — the same rule every web-facing query in this codebase
    # uses, rather than a second rule for this one screen to disagree with.
    #
    # Spelled as IS NULL OR = rather than coalesce(channel, 'web') = 'web'. The
    # two mean the same thing, but Postgres has statistics for the column and
    # none for the expression: it guessed 0.5% of sessions for the coalesce
    # when nine in ten match, chose a nested loop on that guess, and probed
    # the pageviews index once per session — 1.9M buffers for one count.
    # Web means a human on a website: a crawler fetches pages the same way a
    # browser does, so it would otherwise pass the channel check and count as
    # "web" traffic right alongside the person it is indistinguishable from
    # without the separate crawler flag.
    |> then(fn q ->
      case scope[:channel] do
        "web" ->
          where(q, [session: s], (is_nil(s.channel) or s.channel == "web") and not s.crawler)

        "ai" ->
          where(q, [session: s], s.channel == "ai")

        "bots" ->
          where(q, [session: s], s.crawler)

        _ ->
          q
      end
    end)
    |> then(fn q ->
      # Skipped on the Web and Bots tabs: both already have their own fixed
      # answer to "crawler or not" above, so the toggle would either repeat a
      # filter that is already applied or contradict one that defines the tab.
      if Map.get(scope, :exclude_crawlers, false) and scope[:channel] not in ["web", "bots"] do
        where(q, [session: s], not s.crawler)
      else
        q
      end
    end)
  end

  @doc """
  The headline numbers.

  One pass per table, with every count for that table taken as a FILTER of the
  same scan. These were sixteen separate counts — nine of them sequential scans
  of sessions — and none of them can use an index, because the existing ones
  all lead with site_id and this page is about every site at once.
  """
  def counters(scope \\ %{domain: nil, project: nil}, now \\ DateTime.utc_now()) do
    day = DateTime.add(now, -24, :hour)
    hour = DateTime.add(now, -1, :hour)
    minute = DateTime.add(now, -1, :minute)
    # "Active" is a session seen in the last five minutes, which is the
    # shortest window that does not flicker between ticks.
    active = DateTime.add(now, -5, :minute)

    sessions =
      Repo.one(
        from [session: s] in scoped_sessions(scope),
          select: %{
            sessions: count(s.id),
            sessions_24h: filter(count(s.id), s.started_at > ^day),
            sessions_1h: filter(count(s.id), s.started_at > ^hour),
            active_now: filter(count(s.id), s.last_seen_at > ^active),
            ai_sessions: filter(count(s.id), s.channel == "ai"),
            web_sessions: filter(count(s.id), is_nil(s.channel) or s.channel != "ai"),
            anomalous_sessions: filter(count(s.id), s.anomalous)
          }
      )

    pageviews =
      Repo.one(
        from p in scoped_pageviews(scope),
          select: %{
            pageviews: count(p.id),
            pageviews_24h: filter(count(p.id), p.entered_at > ^day)
          }
      )

    events =
      Repo.one(
        from e in scoped_events(scope),
          select: %{
            events: count(e.id),
            events_24h: filter(count(e.id), e.occurred_at > ^day),
            events_1h: filter(count(e.id), e.occurred_at > ^hour),
            events_1m: filter(count(e.id), e.occurred_at > ^minute)
          }
      )

    # Crawler reporting deliberately ignores `exclude_crawlers` — the stat says
    # how many crawler sessions exist on this scope, which is exactly the
    # number that goes to zero and stops meaning anything once the toggle has
    # already removed them from `sessions`.
    crawlers =
      Repo.one(
        from [session: s] in scoped_sessions(Map.put(scope, :exclude_crawlers, false)),
          select: %{
            crawler_sessions: filter(count(s.id), s.crawler),
            crawler_sessions_24h: filter(count(s.id), s.crawler and s.started_at > ^day)
          }
      )

    %{
      users: Repo.aggregate(User, :count),
      users_confirmed: Repo.aggregate(from(u in User, where: not is_nil(u.confirmed_at)), :count),
      sites: Repo.aggregate(Site, :count),
      sites_claimed: Repo.aggregate(from(s in Site, where: not is_nil(s.user_id)), :count),
      forms: Repo.aggregate(FormCapture, :count),
      queue_depth: queue_depth()
    }
    |> Map.merge(sessions)
    |> Map.merge(pageviews)
    |> Map.merge(events)
    |> Map.merge(crawlers)
  end

  @doc """
  The tables and breakdowns. Heavier, so refreshed on a slower cadence than the
  counters above.
  """
  def detail(scope \\ %{domain: nil, project: nil}, now \\ DateTime.utc_now()) do
    %{
      users: users_with_activity(),
      # The lists that drive the drill-down deliberately ignore their own half
      # of the scope: a domain list that only ever showed the domain you already
      # picked would be a control you cannot get out of.
      projects: top_projects(%{scope | project: nil}, now),
      domains: top_domains(%{scope | domain: nil}, now),
      crawlers: top_crawlers(scope, now),
      countries: top_countries(scope, now),
      channels: sessions_by_channel(scope, now),
      hourly: events_per_hour(scope, now),
      recent_sessions: recent_sessions(scope),
      top_paths: top_paths(scope, now)
    }
  end

  # Thirty minutes is the conventional "active users" figure; thirty seconds is
  # who is touching the box as you watch. Both, because they answer different
  # questions — how busy is it, and is anything happening right now.
  @active_window_ms 30 * 60 * 1000
  @live_window_ms 30 * 1000
  # High enough that a busy half hour is still shown in full — the table
  # scrolls rather than the deployment losing visits off the bottom of it.
  @live_list_limit 200

  @doc """
  Who is on the deployment right now, across every account.

  Separate from `counters/2` because it runs on every tick while the heavier
  breakdowns run once a minute: this is the one number on the page that is
  worthless if it is a minute old.
  """
  def active_now(scope \\ %{domain: nil, project: nil}, now \\ DateTime.utc_now()) do
    active_since = DateTime.add(now, -@active_window_ms, :millisecond)
    live_since = DateTime.add(now, -@live_window_ms, :millisecond)

    # One pass over the active sessions, and everything else — the totals, the
    # sparkline, which to list — worked out from those rows. Finding them
    # means a sequential scan of sessions whatever the query looks like (no
    # index covers last_seen_at), so this was three of those scans per tick;
    # the rows themselves are only the last thirty minutes' worth.
    active =
      Repo.all(
        from [session: s] in scoped_sessions(scope),
          where: s.last_seen_at >= ^active_since,
          select: %{
            id: s.id,
            visitor_token: s.visitor_token,
            site_id: s.site_id,
            crawler: s.crawler,
            started_at: s.started_at,
            last_seen_at: s.last_seen_at
          }
      )

    totals = %{
      sessions: length(active),
      visitors:
        active |> Enum.map(& &1.visitor_token) |> Enum.reject(&is_nil/1) |> distinct_count(),
      sites: active |> Enum.map(& &1.site_id) |> distinct_count(),
      crawlers: Enum.count(active, & &1.crawler),
      live_sessions: Enum.count(active, &(DateTime.compare(&1.last_seen_at, live_since) != :lt))
    }

    listed =
      active
      |> Enum.sort_by(& &1.last_seen_at, {:desc, DateTime})
      |> Enum.take(@live_list_limit)
      |> Enum.map(& &1.id)

    # Crawler reporting deliberately ignores `exclude_crawlers`, same as
    # counters/2 — the tile says how many crawlers are active regardless of
    # whether the toggle is currently hiding them from the list below it.
    crawlers =
      Repo.aggregate(
        from([session: s] in scoped_sessions(Map.put(scope, :exclude_crawlers, false)),
          where: s.last_seen_at >= ^active_since and s.crawler
        ),
        :count
      )

    sessions =
      Repo.all(
        from s in Session,
          join: site in Site,
          on: site.id == s.site_id,
          where: s.id in ^listed,
          order_by: [desc: s.last_seen_at],
          select: %{
            id: s.id,
            site: site.name,
            key: site.key,
            host: s.host,
            project: s.project,
            user_id: s.user_id,
            channel: s.channel,
            crawler: s.crawler,
            crawler_name: s.crawler_name,
            city: s.city,
            country: s.country,
            entry_path: s.entry_path,
            referrer: s.referrer,
            referrer_host: s.referrer_host,
            pageviews: s.pageview_count,
            dwell_ms: s.dwell_ms,
            ip_hash: s.ip_hash,
            last_seen_at: s.last_seen_at
          }
      )

    totals
    |> Map.put(:crawlers, crawlers)
    |> Map.put(:sessions_list, sessions |> with_events() |> with_scroll())
    |> Map.put(:series, concurrent_series(active, now))
    |> Map.put(:as_of, now)
  end

  # What each listed visit has actually reported.
  #
  # Without this an AI run is a row of em dashes: no host, no entry path, no
  # pageviews and no dwell, because a tool reporting through the ping API has
  # none of those by construction. Everything it did is in its events, and the
  # panel was showing every column except the one with the answer in it.
  #
  # Two small queries against the listed ids rather than a join on the main
  # one, so the panel's own limit bounds the work: at most @live_list_limit
  # rows, whatever the deployment is doing.
  defp with_events([]), do: []

  defp with_events(sessions) do
    ids = Enum.map(sessions, & &1.id)

    counts =
      Repo.all(
        from e in Event,
          where: e.session_id in ^ids and not is_nil(e.name),
          group_by: e.session_id,
          select: {e.session_id, count(e.id)}
      )
      |> Map.new()

    # DISTINCT ON is the cheap way to the newest row per session; an aggregate
    # can give the latest time but not the name that came with it.
    latest =
      Repo.all(
        from e in Event,
          where: e.session_id in ^ids and not is_nil(e.name),
          distinct: e.session_id,
          # id breaks the tie. Events reported in one batch share a timestamp,
          # so ordering on occurred_at alone leaves "latest" to whatever the
          # planner returns first — which is how a run whose last act was
          # tool_called showed run_started instead.
          order_by: [asc: e.session_id, desc: e.occurred_at, desc: e.id],
          select: {e.session_id, e.name}
      )
      |> Map.new()

    Enum.map(sessions, fn session ->
      session
      |> Map.put(:events, Map.get(counts, session.id, 0))
      |> Map.put(:last_event, Map.get(latest, session.id))
    end)
  end

  # How far down the page each visit currently sits, not how far down the
  # deepest page it ever visited: `session.max_scroll_pct` only grows, so a
  # visit that scrolled 90% of a long page and then moved to a short one
  # would still read 90% here. The newest pageview's own scroll is what a
  # realtime view is actually asking about.
  defp with_scroll([]), do: []

  defp with_scroll(sessions) do
    ids = Enum.map(sessions, & &1.id)

    scroll_by_session =
      Repo.all(
        from p in Pageview,
          where: p.session_id in ^ids,
          distinct: p.session_id,
          order_by: [asc: p.session_id, desc: p.seq],
          select: {p.session_id, p.max_scroll_pct}
      )
      |> Map.new()

    Enum.map(sessions, &Map.put(&1, :scroll_pct, Map.get(scroll_by_session, &1.id)))
  end

  # Every minute of the last thirty, including the quiet ones, and a session
  # counted in every minute it spanned rather than only the one it was last
  # seen in. See the note on the same function in WebAnalytics.Analytics.
  defp concurrent_series(active, now) do
    start = %{DateTime.add(now, -29, :minute) | second: 0, microsecond: {0, 0}}

    for offset <- 0..29 do
      at = DateTime.add(start, offset, :minute)
      until = DateTime.add(at, 60, :second)

      count =
        Enum.count(active, fn %{started_at: started_at, last_seen_at: last_seen_at} ->
          DateTime.compare(started_at, until) == :lt and
            DateTime.compare(last_seen_at, at) != :lt
        end)

      %{at: at, sessions: count}
    end
  end

  @doc "Facts about the deployment itself, which change rarely."
  def system do
    %{
      version: Application.spec(:web_analytics, :vsn) |> to_string(),
      elixir: System.version(),
      otp: System.otp_release() |> to_string(),
      uptime_ms: :erlang.statistics(:wall_clock) |> elem(0),
      node: to_string(Node.self()),
      schedulers: System.schedulers_online(),
      memory_mb: div(:erlang.memory(:total), 1_048_576),
      geoip: WebAnalytics.Geo.Database.loaded?(),
      mailer: mailer_adapter(),
      database_size: database_size(),
      table_sizes: table_sizes()
    }
  end

  @windows [:hour, :day, :week, :month, :all]

  @doc "The activity windows the sites table can be ranked over."
  def windows, do: @windows

  @doc """
  Every site, ranked by how busy it has been over `window`.

  Counted with one grouped query per table rather than one join across all
  three: joining sessions, pageviews and events onto sites multiplies the rows
  before it counts them, and the numbers come out as the product of the three
  rather than the three. Four indexed aggregates are both correct and cheaper.
  """
  def sites(window \\ :day, now \\ DateTime.utc_now(), scope \\ %{domain: nil, project: nil}) do
    since = window_start(window, now)

    views = counts_by_site(scoped_pageviews(scope), :entered_at, since)
    events = counts_by_site(scoped_events(scope), :occurred_at, since)
    sessions = counts_by_site(scoped_sessions(scope), :started_at, since)
    last_seen = last_seen_by_site()

    Repo.all(
      from s in Site,
        left_join: u in User,
        on: u.id == s.user_id,
        select: %{
          id: s.id,
          key: s.key,
          name: s.name,
          domain: s.domain,
          owner: u.email,
          claimed_at: s.claimed_at,
          inserted_at: s.inserted_at
        }
    )
    |> Enum.map(fn site ->
      site
      |> Map.put(:views, Map.get(views, site.id, 0))
      |> Map.put(:events, Map.get(events, site.id, 0))
      |> Map.put(:sessions, Map.get(sessions, site.id, 0))
      |> Map.put(:last_seen, Map.get(last_seen, site.id))
    end)
    # Views first because that is the question being asked — who is busiest —
    # with events and sessions breaking ties rather than a site with no
    # pageviews sorting arbitrarily among the other empty ones.
    |> then(fn rows ->
      # Under a filter, an account with nothing on that domain or project is not
      # a quiet account — it is not part of the question being asked.
      if scoped?(scope) do
        Enum.reject(rows, &(&1.views == 0 and &1.events == 0 and &1.sessions == 0))
      else
        rows
      end
    end)
    |> Enum.sort_by(&{&1.views, &1.events, &1.sessions}, :desc)
  end

  defp window_start(:all, _now), do: nil
  defp window_start(:hour, now), do: DateTime.add(now, -1, :hour)
  defp window_start(:day, now), do: DateTime.add(now, -24, :hour)
  defp window_start(:week, now), do: DateTime.add(now, -7, :day)
  defp window_start(:month, now), do: DateTime.add(now, -30, :day)
  defp window_start(_other, now), do: window_start(:day, now)

  defp counts_by_site(queryable, _field, nil) do
    Repo.all(from r in queryable, group_by: r.site_id, select: {r.site_id, count(r.id)})
    |> Map.new()
  end

  defp counts_by_site(queryable, field, since) do
    Repo.all(
      from r in queryable,
        where: field(r, ^field) > ^since,
        group_by: r.site_id,
        select: {r.site_id, count(r.id)}
    )
    |> Map.new()
  end

  # Always all-time: "last seen" answers whether a site is alive at all, and a
  # windowed version of it would just be the window's edge for everything busy.
  defp last_seen_by_site do
    Repo.all(from s in Session, group_by: s.site_id, select: {s.site_id, max(s.last_seen_at)})
    |> Map.new()
  end

  # -- tables ---------------------------------------------------------------

  defp users_with_activity do
    Repo.all(
      from u in User,
        left_join: s in Site,
        on: s.user_id == u.id,
        group_by: u.id,
        order_by: [desc: u.inserted_at],
        select: %{
          id: u.id,
          email: u.email,
          admin: u.admin,
          confirmed_at: u.confirmed_at,
          inserted_at: u.inserted_at,
          sites: count(s.id)
        }
    )
  end

  defp top_projects(scope, now) do
    since = DateTime.add(now, -30, :day)

    Repo.all(
      from [session: s] in scoped_sessions(scope),
        where: not is_nil(s.project) and s.started_at > ^since,
        group_by: [s.project, s.channel],
        order_by: [desc: count(s.id)],
        limit: 25,
        select: %{
          project: s.project,
          channel: s.channel,
          sessions: count(s.id),
          pageviews: coalesce(sum(s.pageview_count), 0),
          accounts: count(s.site_id, :distinct),
          last_seen: max(s.last_seen_at)
        }
    )
  end

  # Across every account, so the operator can see which domains this deployment
  # is actually carrying rather than which accounts exist.
  defp top_domains(scope, now) do
    since = DateTime.add(now, -30, :day)

    Repo.all(
      from [session: s] in scoped_sessions(scope),
        join: site in Site,
        on: site.id == s.site_id,
        where: not is_nil(s.host) and s.started_at > ^since,
        group_by: s.host,
        order_by: [desc: count(s.id)],
        limit: 25,
        select: %{
          name: s.host,
          sessions: count(s.id),
          pageviews: coalesce(sum(s.pageview_count), 0),
          accounts: count(site.id, :distinct),
          last_seen: max(s.last_seen_at)
        }
    )
  end

  defp top_crawlers(scope, now) do
    since = DateTime.add(now, -30, :day)

    # Deliberately ignores `exclude_crawlers`: a table that exists to describe
    # crawler traffic would go blank the moment the toggle hid it, which is
    # the one time a reader is most likely to open it.
    Repo.all(
      from [session: s] in scoped_sessions(Map.put(scope, :exclude_crawlers, false)),
        where: s.crawler and s.started_at > ^since,
        group_by: [s.crawler_name, s.crawler_kind],
        order_by: [desc: count(s.id)],
        limit: 25,
        select: %{
          name: s.crawler_name,
          kind: s.crawler_kind,
          sessions: count(s.id),
          pageviews: sum(s.pageview_count),
          last_seen: max(s.last_seen_at)
        }
    )
  end

  defp top_countries(scope, now) do
    since = DateTime.add(now, -30, :day)

    Repo.all(
      from [session: s] in scoped_sessions(scope),
        where: not is_nil(s.country) and s.started_at > ^since,
        group_by: [s.country, s.country_code],
        order_by: [desc: count(s.id)],
        limit: 15,
        select: %{country: s.country, code: s.country_code, sessions: count(s.id)}
    )
  end

  defp sessions_by_channel(scope, now) do
    since = DateTime.add(now, -30, :day)

    # Older sessions have a null channel and newer ones say "web" outright, so
    # grouping on the raw column yields two rows that both render as "web".
    #
    # The expression is repeated in GROUP BY rather than referenced by an
    # alias: in Postgres a GROUP BY name that matches an input column always
    # means that column, never the output alias, so `selected_as(:channel)`
    # here would silently group by the raw column while displaying the
    # coalesced one — the counts split, and the page looks merged.
    Repo.all(
      from [session: s] in scoped_sessions(scope),
        where: s.started_at > ^since,
        group_by: fragment("coalesce(?, 'web')", s.channel),
        order_by: [desc: count(s.id)],
        select: %{
          channel: fragment("coalesce(?, 'web')", s.channel),
          sessions: count(s.id)
        }
    )
  end

  defp top_paths(scope, now) do
    since = DateTime.add(now, -7, :day)

    Repo.all(
      from p in scoped_pageviews(scope),
        join: s in Site,
        on: s.id == p.site_id,
        where: p.entered_at > ^since,
        group_by: [p.path, s.name],
        order_by: [desc: count(p.id)],
        limit: 20,
        select: %{path: p.path, site: s.name, views: count(p.id)}
    )
  end

  defp recent_sessions(scope) do
    Repo.all(
      from [session: s] in scoped_sessions(scope),
        join: site in Site,
        on: site.id == s.site_id,
        order_by: [desc: s.last_seen_at],
        limit: 25,
        select: %{
          id: s.id,
          site: site.name,
          key: site.key,
          channel: s.channel,
          project: s.project,
          user_id: s.user_id,
          crawler_name: s.crawler_name,
          country: s.country,
          city: s.city,
          entry_path: s.entry_path,
          referrer: s.referrer,
          referrer_host: s.referrer_host,
          pageviews: s.pageview_count,
          dwell_ms: s.dwell_ms,
          anomalous: s.anomalous,
          ip_hash: s.ip_hash,
          last_seen_at: s.last_seen_at
        }
    )
  end

  # Bucketed in SQL rather than in Elixir: pulling 24 hours of rows back to count
  # them here would be the most expensive query on the page by a wide margin.
  defp events_per_hour(scope, now) do
    since = DateTime.add(now, -24, :hour)

    rows =
      Repo.all(
        from e in scoped_events(scope),
          where: e.occurred_at > ^since,
          group_by: selected_as(:bucket),
          order_by: selected_as(:bucket),
          select: %{
            bucket: selected_as(fragment("date_trunc('hour', ?)", e.occurred_at), :bucket),
            count: count(e.id)
          }
      )
      |> Map.new(fn %{bucket: bucket, count: count} -> {unix(bucket), count} end)

    # Every hour present, including the empty ones, so the chart shows a gap as a
    # gap rather than closing over it.
    start = now |> DateTime.add(-23, :hour) |> truncate_hour()

    for offset <- 0..23 do
      at = DateTime.add(start, offset, :hour)
      %{at: at, count: Map.get(rows, unix(at), 0)}
    end
  end

  # date_trunc comes back without a time zone, so Postgres hands Ecto a
  # NaiveDateTime for the bucket while the range we build here is a DateTime.
  # Both are UTC; this is the one place that has to know it.
  defp unix(%DateTime{} = at), do: DateTime.to_unix(at)

  defp unix(%NaiveDateTime{} = at),
    do: at |> DateTime.from_naive!("Etc/UTC") |> DateTime.to_unix()

  # -- system ---------------------------------------------------------------

  defp database_size do
    case Repo.query("SELECT pg_size_pretty(pg_database_size(current_database()))") do
      {:ok, %{rows: [[size]]}} -> size
      _ -> "unknown"
    end
  end

  defp table_sizes do
    query = """
    SELECT relname, n_live_tup, pg_size_pretty(pg_total_relation_size(relid))
    FROM pg_stat_user_tables
    ORDER BY pg_total_relation_size(relid) DESC
    LIMIT 12
    """

    case Repo.query(query) do
      {:ok, %{rows: rows}} ->
        Enum.map(rows, fn [name, rows_estimate, size] ->
          %{name: name, rows: rows_estimate, size: size}
        end)

      _ ->
        []
    end
  end

  defp mailer_adapter do
    case Application.get_env(:web_analytics, WebAnalytics.Mailer)[:adapter] do
      nil -> "not configured"
      adapter -> adapter |> Module.split() |> List.last()
    end
  end

  # The collector is a GenServer, and a dashboard must never be the reason the
  # ingest path stalls. If it is busy enough not to answer promptly, that is
  # itself the interesting answer.
  defp queue_depth do
    Collector.queue_size()
  catch
    :exit, _ -> :unavailable
  end

  # -- helpers --------------------------------------------------------------

  defp distinct_count(values), do: values |> MapSet.new() |> MapSet.size()

  defp truncate_hour(datetime) do
    %{datetime | minute: 0, second: 0, microsecond: {0, 0}}
  end
end
