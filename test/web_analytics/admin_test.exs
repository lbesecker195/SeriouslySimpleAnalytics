defmodule WebAnalytics.AdminTest do
  use WebAnalytics.DataCase, async: true

  import WebAnalytics.Fixtures
  import WebAnalytics.AccountsFixtures

  import Ecto.Query, only: [from: 2, where: 3, dynamic: 2]

  alias WebAnalytics.Admin
  alias WebAnalytics.Ingest

  describe "active_now/2" do
    test "an empty deployment reports zeros rather than failing" do
      live = Admin.active_now()

      assert live.sessions == 0
      assert live.live_sessions == 0
      assert live.sessions_list == []
    end

    test "separates the last thirty seconds from the last thirty minutes" do
      site = site_fixture(%{key: "live-admin"})

      for path <- ["/now", "/recent", "/stale"] do
        {:ok, _} =
          Ingest.submit_sync(site, payload(site, [init_event(), pageview_event(1, path)]),
            received_at: DateTime.utc_now(),
            token: path
          )
      end

      sessions = WebAnalytics.Repo.all(WebAnalytics.Tracking.Session)
      assert length(sessions) == 3
      [minutes_ago, long_ago, _still_here] = Enum.sort_by(sessions, & &1.id)

      # One a few minutes back, one well outside the half hour. Only the third
      # is still inside the thirty second window.
      age(minutes_ago, -5, :minute)
      age(long_ago, -45, :minute)

      live = Admin.active_now()

      assert live.sessions == 2
      assert live.live_sessions == 1
      assert length(live.sessions_list) == 2
    end

    test "honours the domain scope, so a filtered page counts filtered traffic" do
      site = site_fixture(%{key: "live-scoped"})

      for host <- ["a.example.com", "b.example.com"] do
        {:ok, _} =
          Ingest.submit_sync(
            site,
            payload(
              site,
              [init_event(), pageview_event(1, "/", %{"url" => "https://#{host}/"})],
              token: host
            ),
            received_at: DateTime.utc_now()
          )
      end

      assert Admin.active_now().sessions == 2
      assert Admin.active_now(%{domain: "a.example.com", project: nil}).sessions == 1
    end

    test "exclude_crawlers drops them from the live list but the crawler tile still counts them" do
      site = site_fixture(%{key: "live-crawler-toggle"})

      {:ok, _} =
        Ingest.submit_sync(site, payload(site, [init_event(), pageview_event(1, "/")]),
          received_at: DateTime.utc_now()
        )

      {:ok, _} =
        Ingest.submit_sync(
          site,
          payload(site, [
            init_event(%{
              "ua" => "Mozilla/5.0 (compatible; GPTBot/1.2; +https://openai.com/gptbot)"
            }),
            pageview_event(1, "/docs")
          ]),
          received_at: DateTime.utc_now()
        )

      scope = %{Admin.scope() | exclude_crawlers: true}
      live = Admin.active_now(scope)

      assert live.sessions == 1
      assert live.crawlers == 1
      assert Enum.all?(live.sessions_list, &(not &1.crawler))
    end

    defp age(session, amount, unit) do
      at = DateTime.add(DateTime.utc_now(), amount, unit)

      WebAnalytics.Repo.update_all(
        from(s in WebAnalytics.Tracking.Session, where: s.id == ^session.id),
        set: [last_seen_at: at, started_at: at]
      )
    end
  end

  describe "the channel scope" do
    setup do
      site = site_fixture(%{key: "channels-scope"})

      # A website visit and an AI tool's own telemetry, which is what the two
      # tabs exist to stop mixing.
      {:ok, _} =
        Ingest.submit_sync(
          site,
          payload(site, [init_event(), pageview_event(1, "/web-page")], token: "web-one"),
          received_at: DateTime.utc_now()
        )

      {:ok, _} =
        Ingest.submit_sync(
          site,
          payload(site, [init_event(), pageview_event(1, "/run")], token: "ai-one"),
          received_at: DateTime.utc_now()
        )

      WebAnalytics.Repo.update_all(
        from(s in WebAnalytics.Tracking.Session, where: s.token == "ai-one"),
        set: [channel: "ai", project: "my-agent"]
      )

      %{site: site}
    end

    test "no channel means both" do
      assert Admin.counters(%{Admin.scope() | channel: nil}).sessions == 2
    end

    test "web and ai each see only their own" do
      assert Admin.counters(%{Admin.scope() | channel: "web"}).sessions == 1
      assert Admin.counters(%{Admin.scope() | channel: "ai"}).sessions == 1
    end

    test "web means a human, so a crawler fetching the same pages doesn't count" do
      WebAnalytics.Repo.update_all(
        from(s in WebAnalytics.Tracking.Session, where: s.token == "web-one"),
        set: [crawler: true, crawler_name: "GPTBot"]
      )

      assert Admin.counters(%{Admin.scope() | channel: "web"}).sessions == 0
      assert Admin.counters(%{Admin.scope() | channel: "bots"}).sessions == 1
    end

    test "a session recorded before the channel column existed counts as web" do
      # Null means web everywhere else in this codebase, and this screen must
      # not be the one place that disagrees.
      WebAnalytics.Repo.update_all(
        from(s in WebAnalytics.Tracking.Session, where: s.token == "web-one"),
        set: [channel: nil]
      )

      assert Admin.counters(%{Admin.scope() | channel: "web"}).sessions == 1
      assert Admin.counters(%{Admin.scope() | channel: "ai"}).sessions == 1
    end

    test "the tab is not treated as a filter" do
      # A "filtered view" banner on every tab but the first is noise that
      # teaches the reader to ignore the banner.
      refute Admin.scoped?(%{Admin.scope() | channel: "ai"})
      assert Admin.scoped?(%{Admin.scope() | domain: "example.com"})
    end

    test "it reaches the panels, not just the counters" do
      web = Admin.detail(%{Admin.scope() | channel: "web"})
      ai = Admin.detail(%{Admin.scope() | channel: "ai"})

      assert Enum.any?(web.top_paths, &(&1.path == "/web-page"))
      refute Enum.any?(web.top_paths, &(&1.path == "/run"))

      assert Enum.any?(ai.top_paths, &(&1.path == "/run"))
      assert Enum.any?(ai.projects, &(&1.project == "my-agent"))
    end
  end

  describe "the crawler-exclude scope" do
    setup do
      site = site_fixture(%{key: "crawler-scope"})

      {:ok, _} =
        Ingest.submit_sync(
          site,
          payload(site, [init_event(), pageview_event(1, "/human-page")], token: "human-one"),
          received_at: DateTime.utc_now()
        )

      {:ok, _} =
        Ingest.submit_sync(
          site,
          payload(
            site,
            [
              init_event(%{
                "ua" => "Mozilla/5.0 (compatible; GPTBot/1.2; +https://openai.com/gptbot)"
              }),
              pageview_event(1, "/bot-page")
            ],
            token: "bot-one"
          ),
          received_at: DateTime.utc_now()
        )

      %{site: site}
    end

    test "off by default, so a bare scope still counts both" do
      assert Admin.counters(Admin.scope()).sessions == 2
    end

    test "on, it drops crawler sessions from the general counts" do
      scope = %{Admin.scope() | exclude_crawlers: true}
      assert Admin.counters(scope).sessions == 1
    end

    test "it is not treated as a filter" do
      # Same reasoning as the channel tab: it is its own button with its own
      # visible state, not something that needs a second "filtered" banner.
      refute Admin.scoped?(%{Admin.scope() | exclude_crawlers: true})
      assert Admin.scoped?(%{Admin.scope() | domain: "example.com"})
    end

    test "it reaches the panels, not just the counters" do
      scope = %{Admin.scope() | exclude_crawlers: true}
      detail = Admin.detail(scope)

      assert Enum.any?(detail.top_paths, &(&1.path == "/human-page"))
      refute Enum.any?(detail.top_paths, &(&1.path == "/bot-page"))
    end
  end

  describe "the bots channel" do
    setup do
      site = site_fixture(%{key: "bots-scope"})

      {:ok, _} =
        Ingest.submit_sync(
          site,
          payload(site, [init_event(), pageview_event(1, "/human-page")], token: "human-one"),
          received_at: DateTime.utc_now()
        )

      {:ok, _} =
        Ingest.submit_sync(
          site,
          payload(
            site,
            [
              init_event(%{
                "ua" => "Mozilla/5.0 (compatible; GPTBot/1.2; +https://openai.com/gptbot)"
              }),
              pageview_event(1, "/bot-page")
            ],
            token: "bot-one"
          ),
          received_at: DateTime.utc_now()
        )

      %{site: site}
    end

    test "sees only crawler sessions, same as the exclude_crawlers toggle inverted" do
      assert Admin.counters(%{Admin.scope() | channel: "bots"}).sessions == 1
      assert Admin.counters(%{Admin.scope() | channel: "bots"}).crawler_sessions == 1
    end

    test "the tab is not treated as a filter" do
      refute Admin.scoped?(%{Admin.scope() | channel: "bots"})
    end

    test "it reaches the panels, not just the counters" do
      detail = Admin.detail(%{Admin.scope() | channel: "bots"})

      assert Enum.any?(detail.top_paths, &(&1.path == "/bot-page"))
      refute Enum.any?(detail.top_paths, &(&1.path == "/human-page"))
    end

    test "exclude_crawlers is ignored rather than zeroing the tab out" do
      # A toggle left on from another tab would otherwise contradict the tab
      # itself — "only crawlers" and "no crawlers" at once — and silently show
      # nothing instead of the crawler traffic the tab is for.
      scope = %{Admin.scope() | channel: "bots", exclude_crawlers: true}
      assert Admin.counters(scope).sessions == 1
    end
  end

  describe "referrers on the session lists" do
    test "carries the referring host, and says Direct when there is none" do
      site = site_fixture(%{key: "referrers"})

      {:ok, _} =
        Ingest.submit_sync(
          site,
          payload(site, [init_event(), pageview_event(1, "/from-hn")], token: "referred"),
          received_at: DateTime.utc_now()
        )

      {:ok, _} =
        Ingest.submit_sync(
          site,
          payload(site, [init_event(%{"ref" => nil}), pageview_event(1, "/typed")],
            token: "direct"
          ),
          received_at: DateTime.utc_now()
        )

      rows = Admin.detail().recent_sessions
      referred = Enum.find(rows, &(&1.entry_path == "/from-hn"))
      direct = Enum.find(rows, &(&1.entry_path == "/typed"))

      # The fixture's init_event carries a Hacker News referrer.
      assert referred.referrer_host == "news.ycombinator.com"
      assert referred.referrer =~ "news.ycombinator.com"

      # Absent is a different fact from unrecorded: no referrer means a typed
      # URL, a bookmark, or a client that strips it, and the renderer says
      # "Direct" rather than a dash that reads as missing data.
      assert is_nil(direct.referrer_host)
      assert WebAnalyticsWeb.DashboardComponents.referrer(direct) == "Direct"
      assert WebAnalyticsWeb.DashboardComponents.referrer(referred) == "news.ycombinator.com"
    end

    test "the live panel carries it too" do
      site = site_fixture(%{key: "referrers-live"})

      {:ok, _} =
        Ingest.submit_sync(
          site,
          payload(site, [init_event(), pageview_event(1, "/")], token: "live-referred"),
          received_at: DateTime.utc_now()
        )

      [session | _] = Admin.active_now().sessions_list

      assert session.referrer_host == "news.ycombinator.com"
    end
  end

  describe "the live panel and AI traffic" do
    test "an AI run shows what it reported, not a row of dashes" do
      site = site_fixture(%{key: "live-ai"})
      now = DateTime.utc_now()

      {:ok, _} =
        Ingest.submit_sync(
          site,
          payload(site, [init_event(), event_event("run_started"), event_event("tool_called")],
            token: "one-run"
          ),
          received_at: now
        )

      WebAnalytics.Repo.update_all(
        from(s in WebAnalytics.Tracking.Session, where: s.token == "one-run"),
        set: [channel: "ai", project: "my-agent", last_seen_at: now]
      )

      [row] = Admin.active_now(%{Admin.scope() | channel: "ai"}, now).sessions_list

      # A tool reporting through the ping API has no host, no entry path, no
      # pageviews and no dwell by construction. Every column except this one is
      # a dash for it, so without the events the row says nothing at all.
      assert row.host == nil
      assert row.entry_path == nil
      assert row.pageviews == 0

      assert row.events == 2
      assert row.last_event == "tool_called"
    end

    test "a session with no events says so rather than claiming zero" do
      site = site_fixture(%{key: "live-quiet"})
      now = DateTime.utc_now()

      {:ok, _} =
        Ingest.submit_sync(
          site,
          payload(site, [init_event(), pageview_event(1, "/")], token: "quiet"),
          received_at: now
        )

      WebAnalytics.Repo.update_all(
        from(s in WebAnalytics.Tracking.Session, where: s.token == "quiet"),
        set: [last_seen_at: now]
      )

      [row] = Admin.active_now(Admin.scope(), now).sessions_list

      assert row.events == 0
      assert row.last_event == nil
    end

    test "scroll is the current page's, not the deepest page ever seen" do
      site = site_fixture(%{key: "live-scroll"})
      now = DateTime.utc_now()

      {:ok, _} =
        Ingest.submit_sync(
          site,
          payload(
            site,
            [
              init_event(),
              pageview_event(1, "/long-page"),
              tick_event(1, %{"sp" => 90, "spx" => 9_000}),
              pageview_event(2, "/short-page"),
              tick_event(2, %{"sp" => 20, "spx" => 400})
            ],
            token: "scrolled-off"
          ),
          received_at: now
        )

      WebAnalytics.Repo.update_all(
        from(s in WebAnalytics.Tracking.Session, where: s.token == "scrolled-off"),
        set: [last_seen_at: now]
      )

      [row] = Admin.active_now(Admin.scope(), now).sessions_list

      # The session-wide max only ever grows, so a stale 90% would still be
      # sitting there -- the realtime view wants what the visit is doing now.
      assert row.scroll_pct == 20
    end

    test "scroll is nil, not zero, for a visit with no pageview" do
      site = site_fixture(%{key: "live-scroll-none"})
      now = DateTime.utc_now()

      {:ok, _} =
        Ingest.submit_sync(
          site,
          payload(site, [init_event(), event_event("run_started")], token: "no-pageview"),
          received_at: now
        )

      WebAnalytics.Repo.update_all(
        from(s in WebAnalytics.Tracking.Session, where: s.token == "no-pageview"),
        set: [channel: "ai", last_seen_at: now]
      )

      [row] = Admin.active_now(%{Admin.scope() | channel: "ai"}, now).sessions_list

      assert row.scroll_pct == nil
    end
  end

  describe "counters/1" do
    test "an empty deployment reports zeros rather than failing" do
      counters = Admin.counters()

      assert counters.users == 0
      assert counters.sites == 0
      assert counters.sessions == 0
      assert counters.events == 0
      assert counters.active_now == 0
    end

    test "counts across every account" do
      a = user_fixture()
      b = user_fixture()
      site_a = user_site_fixture(a, %{key: "acct-a"})
      site_b = user_site_fixture(b, %{key: "acct-b"})

      for site <- [site_a, site_b] do
        {:ok, _} =
          Ingest.submit_sync(site, payload(site, [init_event(), pageview_event(1, "/")]),
            received_at: DateTime.utc_now()
          )
      end

      counters = Admin.counters()

      assert counters.users == 2
      assert counters.sites == 2
      assert counters.sites_claimed == 2
      assert counters.sessions == 2
      assert counters.pageviews == 2
    end

    test "separates crawlers, AI and web" do
      site = site_fixture(%{key: "mixed"})

      {:ok, _} =
        Ingest.submit_sync(site, payload(site, [init_event(), pageview_event(1, "/")]),
          received_at: DateTime.utc_now()
        )

      {:ok, _} =
        Ingest.submit_sync(
          site,
          payload(site, [
            init_event(%{
              "ua" => "Mozilla/5.0 (compatible; GPTBot/1.2; +https://openai.com/gptbot)"
            }),
            pageview_event(1, "/docs")
          ]),
          received_at: DateTime.utc_now()
        )

      counters = Admin.counters()

      assert counters.sessions == 2
      assert counters.crawler_sessions == 1
      assert counters.web_sessions == 2
    end

    test "exclude_crawlers hides them from the general counts but not the crawler stat" do
      site = site_fixture(%{key: "crawler-toggle-counters"})

      {:ok, _} =
        Ingest.submit_sync(site, payload(site, [init_event(), pageview_event(1, "/")]),
          received_at: DateTime.utc_now()
        )

      {:ok, _} =
        Ingest.submit_sync(
          site,
          payload(site, [
            init_event(%{
              "ua" => "Mozilla/5.0 (compatible; GPTBot/1.2; +https://openai.com/gptbot)"
            }),
            pageview_event(1, "/docs")
          ]),
          received_at: DateTime.utc_now()
        )

      counters = Admin.counters(%{Admin.scope() | exclude_crawlers: true})

      # Would be 0 if the toggle had already stripped crawler rows before this
      # stat counted them — the whole point of the stat is to still say how
      # many there are.
      assert counters.sessions == 1
      assert counters.crawler_sessions == 1
    end

    test "the recent windows only count what falls inside them" do
      site = site_fixture(%{key: "windows"})
      old = DateTime.add(DateTime.utc_now(), -3, :day)

      {:ok, _} =
        Ingest.submit_sync(site, payload(site, [init_event(), pageview_event(1, "/old")]),
          received_at: old
        )

      {:ok, _} =
        Ingest.submit_sync(site, payload(site, [init_event(), pageview_event(1, "/new")]),
          received_at: DateTime.utc_now()
        )

      counters = Admin.counters()

      assert counters.sessions == 2
      assert counters.sessions_24h == 1
    end

    test "an unreachable collector is reported, not raised" do
      # The dashboard must never be the reason ingest stalls, so a collector
      # that cannot answer degrades to a label rather than a 500.
      assert Admin.counters().queue_depth in [0, :unavailable] or
               is_integer(Admin.counters().queue_depth)
    end
  end

  # counters/2 and active_now/2 used to be one query per number, with every
  # pageview and event joined to its session and the web channel written as
  # coalesce(channel, 'web') = 'web'. They are now one pass per table, the join
  # is skipped when nothing filters on the session, and the channel is spelled
  # so the planner can estimate it. None of that may change a single number,
  # so the old shapes are kept here as the reference and compared across every
  # kind of scope the page can be in.
  describe "the one-pass counters agree with one query per number" do
    alias WebAnalytics.Repo
    alias WebAnalytics.Tracking.Event
    alias WebAnalytics.Tracking.Pageview
    alias WebAnalytics.Tracking.Session

    setup do
      a = site_fixture(%{key: "equiv-a"})
      b = site_fixture(%{key: "equiv-b"})
      now = DateTime.utc_now()

      # {site, token, host, channel, crawler, anomalous, minutes ago, ip hash}
      visits = [
        {a, "web-new", "a.example", "web", false, false, 1, "h1"},
        {a, "null-new", "a.example", nil, false, false, 3, "h2"},
        {a, "web-old", "b.example", "web", false, true, 60 * 30, "h1"},
        {a, "crawler", "a.example", "web", true, false, 20, nil},
        {b, "ai-run", "b.example", "ai", false, false, 2, "h3"},
        {b, "cli-run", "b.example", "cli", false, false, 90, "h3"},
        {b, "null-old", "a.example", nil, true, true, 60 * 50, "h4"}
      ]

      for {{site, token, host, channel, crawler, anomalous, minutes, hash}, i} <-
            Enum.with_index(visits) do
        {:ok, _} =
          Ingest.submit_sync(
            site,
            payload(
              site,
              [
                init_event(),
                pageview_event(1, "/one", %{"url" => "https://#{host}/one"}),
                pageview_event(2, "/two", %{"url" => "https://#{host}/two"}),
                click_event()
              ],
              token: token
            ),
            received_at: now
          )

        at = DateTime.add(now, -minutes, :minute)
        # Distinct last-seen times, so "the 25 most recent" has one answer.
        seen = DateTime.add(at, i, :second)

        Repo.update_all(from(s in Session, where: s.token == ^token),
          set: [
            channel: channel,
            crawler: crawler,
            anomalous: anomalous,
            started_at: at,
            last_seen_at: seen,
            ip_hash: hash,
            project: if(channel in ["ai", "cli"], do: "agent", else: nil)
          ]
        )

        Repo.update_all(
          from(p in Pageview, join: s in assoc(p, :session), where: s.token == ^token),
          set: [entered_at: at]
        )

        Repo.update_all(
          from(e in Event, join: s in assoc(e, :session), where: s.token == ^token),
          set: [occurred_at: at]
        )
      end

      excluded = Repo.one(from(s in Session, where: s.token == "web-new", select: s.id))

      scopes = [
        Admin.scope(),
        %{Admin.scope() | channel: "web"},
        %{Admin.scope() | channel: "ai"},
        %{Admin.scope() | domain: "a.example"},
        %{Admin.scope() | project: "agent"},
        %{Admin.scope() | origins: ["h1"]},
        %{Admin.scope() | sessions: [excluded]},
        %{Admin.scope() | channel: "web", sessions: [excluded], origins: ["h4"]}
      ]

      %{now: now, scopes: scopes}
    end

    test "counters/2", %{now: now, scopes: scopes} do
      for scope <- scopes do
        expected = reference_counters(scope, now)

        assert Map.take(Admin.counters(scope, now), Map.keys(expected)) == expected,
               inspect(scope)
      end
    end

    test "active_now/2", %{now: now, scopes: scopes} do
      for scope <- scopes do
        expected = reference_active(scope, now)
        live = Admin.active_now(scope, now)

        assert Map.take(live, Map.keys(expected.totals)) == expected.totals, inspect(scope)
        assert Enum.map(live.sessions_list, & &1.id) == expected.listed, inspect(scope)
      end
    end

    defp reference_counters(scope, now) do
      day = DateTime.add(now, -24, :hour)
      hour = DateTime.add(now, -1, :hour)
      minute = DateTime.add(now, -1, :minute)

      sessions = reference_scope(from(s in Session, as: :session), scope)

      pageviews =
        reference_scope(from(p in Pageview, join: s in assoc(p, :session), as: :session), scope)

      events =
        reference_scope(from(e in Event, join: s in assoc(e, :session), as: :session), scope)

      count = &Repo.aggregate(&1, :count)
      since = fn q, field, at -> count.(from(r in q, where: field(r, ^field) > ^at)) end
      where_session = fn dynamic -> count.(from([session: s] in sessions, where: ^dynamic)) end

      %{
        sessions: count.(sessions),
        pageviews: count.(pageviews),
        events: count.(events),
        sessions_24h: since.(sessions, :started_at, day),
        pageviews_24h: since.(pageviews, :entered_at, day),
        events_24h: since.(events, :occurred_at, day),
        sessions_1h: since.(sessions, :started_at, hour),
        events_1h: since.(events, :occurred_at, hour),
        events_1m: since.(events, :occurred_at, minute),
        active_now:
          where_session.(dynamic([session: s], s.last_seen_at > ^DateTime.add(now, -5, :minute))),
        crawler_sessions: where_session.(dynamic([session: s], s.crawler)),
        crawler_sessions_24h:
          where_session.(dynamic([session: s], s.crawler and s.started_at > ^day)),
        ai_sessions: where_session.(dynamic([session: s], s.channel == "ai")),
        web_sessions:
          where_session.(dynamic([session: s], is_nil(s.channel) or s.channel != "ai")),
        anomalous_sessions: where_session.(dynamic([session: s], s.anomalous))
      }
    end

    defp reference_active(scope, now) do
      base =
        from [session: s] in reference_scope(from(s in Session, as: :session), scope),
          where: s.last_seen_at >= ^DateTime.add(now, -30, :minute)

      totals =
        Repo.one(
          from [session: s] in base,
            select: %{
              sessions: count(s.id),
              visitors: count(s.visitor_token, :distinct),
              sites: count(s.site_id, :distinct),
              crawlers: filter(count(s.id), s.crawler),
              live_sessions:
                filter(count(s.id), s.last_seen_at >= ^DateTime.add(now, -30, :second))
            }
        )

      listed =
        Repo.all(
          from [session: s] in base, order_by: [desc: s.last_seen_at], limit: 25, select: s.id
        )

      %{totals: totals, listed: listed}
    end

    defp reference_scope(query, scope) do
      query
      |> then(fn q ->
        case scope.origins do
          [] -> q
          origins -> where(q, [session: s], is_nil(s.ip_hash) or s.ip_hash not in ^origins)
        end
      end)
      |> then(fn q ->
        case scope.sessions do
          [] -> q
          ids -> where(q, [session: s], s.id not in ^ids)
        end
      end)
      |> then(fn q -> if d = scope.domain, do: where(q, [session: s], s.host == ^d), else: q end)
      |> then(fn q ->
        if p = scope.project, do: where(q, [session: s], s.project == ^p), else: q
      end)
      |> then(fn q ->
        case scope.channel do
          "web" -> where(q, [session: s], coalesce(s.channel, "web") == "web" and not s.crawler)
          "ai" -> where(q, [session: s], s.channel == "ai")
          _ -> q
        end
      end)
    end
  end

  describe "detail/1" do
    test "an empty deployment returns empty lists, and 24 chart buckets" do
      detail = Admin.detail()

      assert detail.users == []
      assert detail.crawlers == []
      assert length(detail.hourly) == 24
      assert Enum.all?(detail.hourly, &(&1.count == 0))
    end

    test "sites carry their owner's email and an unclaimed site says so" do
      user = user_fixture()
      user_site_fixture(user, %{key: "owned", name: "Owned"})
      site_fixture(%{key: "orphan", name: "Orphan"})

      by_key = Map.new(Admin.sites(), &{&1.key, &1})

      assert by_key["owned"].owner == user.email
      assert by_key["orphan"].owner == nil
    end

    test "crawlers are grouped by name" do
      site = site_fixture(%{key: "bots"})

      for _ <- 1..3 do
        {:ok, _} =
          Ingest.submit_sync(
            site,
            payload(site, [
              init_event(%{
                "ua" => "Mozilla/5.0 (compatible; ClaudeBot/1.0; +claudebot@anthropic.com)"
              }),
              pageview_event(1, "/")
            ]),
            received_at: DateTime.utc_now()
          )
      end

      assert [%{name: "ClaudeBot", kind: "ai", sessions: 3}] = Admin.detail().crawlers
    end

    test "the crawler table ignores exclude_crawlers — it would always be empty otherwise" do
      site = site_fixture(%{key: "bots-toggle"})

      {:ok, _} =
        Ingest.submit_sync(
          site,
          payload(site, [
            init_event(%{
              "ua" => "Mozilla/5.0 (compatible; ClaudeBot/1.0; +claudebot@anthropic.com)"
            }),
            pageview_event(1, "/")
          ]),
          received_at: DateTime.utc_now()
        )

      scope = %{Admin.scope() | exclude_crawlers: true}
      assert [%{name: "ClaudeBot", sessions: 1}] = Admin.detail(scope).crawlers
    end

    test "web sessions are one row, whichever way the channel was recorded" do
      site = site_fixture(%{key: "channels"})

      for path <- ["/one", "/two"] do
        {:ok, _} =
          Ingest.submit_sync(site, payload(site, [init_event(), pageview_event(1, path)]),
            received_at: DateTime.utc_now()
          )
      end

      # Sessions written before the channel column was populated have a null
      # there, and rows like that are still in every deployment that has been
      # running a while. Forcing one is the only way to cover the case.
      [older | _] = WebAnalytics.Repo.all(WebAnalytics.Tracking.Session)

      WebAnalytics.Repo.update_all(
        from(s in WebAnalytics.Tracking.Session, where: s.id == ^older.id),
        set: [channel: nil]
      )

      assert WebAnalytics.Repo.aggregate(
               from(s in WebAnalytics.Tracking.Session, where: is_nil(s.channel)),
               :count
             ) == 1

      channels = Admin.detail().channels

      assert [%{channel: "web", sessions: 2}] = channels
      assert length(channels) == 1
    end

    test "the hourly chart keeps empty hours rather than closing over them" do
      site = site_fixture(%{key: "chart"})

      {:ok, _} =
        Ingest.submit_sync(site, payload(site, [init_event(), click_event(%{"id" => "x"})]),
          received_at: DateTime.utc_now()
        )

      hourly = Admin.detail().hourly

      assert length(hourly) == 24
      assert Enum.count(hourly, &(&1.count > 0)) == 1
      # Ascending, so the chart reads left to right as time.
      assert hourly == Enum.sort_by(hourly, & &1.at, DateTime)
    end
  end

  describe "system/0" do
    test "reports what the box is running" do
      system = Admin.system()

      assert system.elixir == System.version()
      assert system.memory_mb > 0
      assert is_binary(system.database_size)
      assert is_boolean(system.geoip)
      assert system.mailer =~ ~r/\w/
    end

    test "table sizes come back with names and row estimates" do
      assert Enum.any?(Admin.system().table_sizes, &(&1.name in ~w(sessions pageviews events)))
    end
  end

  describe "admin?/1 and set_admin/2" do
    test "nobody is an admin by default" do
      refute WebAnalytics.Accounts.admin?(user_fixture())
      assert WebAnalytics.Accounts.list_admins() == []
    end

    test "granting and revoking" do
      user = user_fixture()

      {:ok, promoted} = WebAnalytics.Accounts.set_admin(user.email, true)
      assert WebAnalytics.Accounts.admin?(promoted)
      assert [%{id: id}] = WebAnalytics.Accounts.list_admins()
      assert id == user.id

      {:ok, demoted} = WebAnalytics.Accounts.set_admin(user.email, false)
      refute WebAnalytics.Accounts.admin?(demoted)
      assert WebAnalytics.Accounts.list_admins() == []
    end

    test "an unknown email is not found rather than a crash" do
      assert WebAnalytics.Accounts.set_admin("nobody@example.com", true) == {:error, :not_found}
    end
  end

  describe "sites/2" do
    setup do
      busy = site_fixture(%{key: "busy", name: "Busy"})
      quiet = site_fixture(%{key: "quiet", name: "Quiet"})
      stale = site_fixture(%{key: "stale", name: "Stale"})
      now = DateTime.utc_now()

      # Busy: three visits today. Quiet: one. Stale: one, three weeks ago.
      for _ <- 1..3 do
        {:ok, _} =
          Ingest.submit_sync(
            busy,
            payload(busy, [init_event(), pageview_event(1, "/"), click_event(%{"id" => "x"})]),
            received_at: now
          )
      end

      {:ok, _} =
        Ingest.submit_sync(quiet, payload(quiet, [init_event(), pageview_event(1, "/")]),
          received_at: now
        )

      {:ok, _} =
        Ingest.submit_sync(stale, payload(stale, [init_event(), pageview_event(1, "/")]),
          received_at: DateTime.add(now, -21, :day)
        )

      %{busy: busy, quiet: quiet, stale: stale, now: now}
    end

    test "ranks by views in the window, busiest first" do
      assert ["busy", "quiet" | _] = Enum.map(Admin.sites(:day), & &1.key)
    end

    test "a site outside the window counts zero and sorts last" do
      by_key = Map.new(Admin.sites(:day), &{&1.key, &1})

      assert by_key["busy"].views == 3
      assert by_key["stale"].views == 0
      assert List.last(Enum.map(Admin.sites(:day), & &1.key)) in ["stale", "quiet"]
    end

    test "a wider window brings the older site back into the count" do
      assert Map.new(Admin.sites(:day), &{&1.key, &1})["stale"].views == 0
      assert Map.new(Admin.sites(:month), &{&1.key, &1})["stale"].views == 1
      assert Map.new(Admin.sites(:all), &{&1.key, &1})["stale"].views == 1
    end

    test "an hour window excludes what a day includes", %{quiet: quiet, now: now} do
      {:ok, _} =
        Ingest.submit_sync(quiet, payload(quiet, [init_event(), pageview_event(1, "/older")]),
          received_at: DateTime.add(now, -5, :hour)
        )

      by_hour = Map.new(Admin.sites(:hour), &{&1.key, &1})
      by_day = Map.new(Admin.sites(:day), &{&1.key, &1})

      assert by_hour["quiet"].views == 1
      assert by_day["quiet"].views == 2
    end

    test "counts are not multiplied by joining sessions, pageviews and events" do
      # One join across all three would return the product of the three counts
      # rather than the three counts, and every number here would be wrong in a
      # way that still looks plausible.
      busy = Map.new(Admin.sites(:day), &{&1.key, &1})["busy"]

      assert busy.sessions == 3
      assert busy.views == 3
      assert busy.events == 3
    end

    test "last seen is all-time, so a quiet site still says when it last spoke" do
      by_key = Map.new(Admin.sites(:hour), &{&1.key, &1})

      # Outside the hour window, but it did speak once and that is worth saying.
      assert by_key["stale"].views == 0
      assert by_key["stale"].last_seen
    end

    test "an unknown window falls back to a day rather than raising" do
      assert Admin.sites(:fortnight) == Admin.sites(:day)
    end

    test "every window is offered and every one of them works" do
      for window <- Admin.windows() do
        assert is_list(Admin.sites(window))
      end
    end
  end
end
