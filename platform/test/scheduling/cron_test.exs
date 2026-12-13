defmodule Contexla.Platform.Scheduling.CronTest do
  use ExUnit.Case, async: true

  alias Contexla.Platform.Scheduling.Cron

  # Reference datetime: Wednesday 2026-06-03 14:35:00 UTC
  # minute=35, hour=14, day=3, month=6, weekday=3 (Wed, 0=Sun convention)
  @dt ~U[2026-06-03 14:35:00Z]

  describe "wildcard *" do
    test "matches any minute" do
      assert Cron.matches?("* * * * *", @dt)
    end

    test "matches any value in each field" do
      assert Cron.matches?("35 14 3 6 3", @dt)
    end
  end

  describe "step */n" do
    test "*/5 matches multiples of 5" do
      assert Cron.matches?("*/5 * * * *", @dt)
    end

    test "*/7 matches minute 35 (0,7,14,21,28,35,42,49,56)" do
      assert Cron.matches?("*/7 * * * *", @dt)
    end

    test "*/6 does not match minute 35 (0,6,12,18,24,30,36,...)" do
      refute Cron.matches?("*/6 * * * *", @dt)
    end

    test "*/2 matches even hours" do
      assert Cron.matches?("* */2 * * *", @dt)
    end
  end

  describe "range low-high" do
    test "matches value inside range" do
      assert Cron.matches?("30-40 * * * *", @dt)
    end

    test "matches value at range boundary" do
      assert Cron.matches?("35-35 * * * *", @dt)
    end

    test "does not match value outside range" do
      refute Cron.matches?("0-34 * * * *", @dt)
    end

    test "range on hour field" do
      assert Cron.matches?("* 10-16 * * *", @dt)
    end
  end

  describe "list a,b,c" do
    test "matches when value is in list" do
      assert Cron.matches?("10,25,35,50 * * * *", @dt)
    end

    test "does not match when value is not in list" do
      refute Cron.matches?("10,25,36,50 * * * *", @dt)
    end

    test "single-item list behaves like literal" do
      assert Cron.matches?("35 14 * * *", @dt)
    end
  end

  describe "literal values" do
    test "matches exact minute" do
      assert Cron.matches?("35 * * * *", @dt)
    end

    test "does not match wrong minute" do
      refute Cron.matches?("36 * * * *", @dt)
    end

    test "matches exact hour" do
      assert Cron.matches?("* 14 * * *", @dt)
    end

    test "does not match wrong hour" do
      refute Cron.matches?("* 13 * * *", @dt)
    end

    test "matches exact day" do
      assert Cron.matches?("* * 3 * *", @dt)
    end

    test "matches exact month" do
      assert Cron.matches?("* * * 6 *", @dt)
    end

    test "matches exact weekday (Wednesday = 3)" do
      assert Cron.matches?("* * * * 3", @dt)
    end

    test "does not match wrong weekday" do
      refute Cron.matches?("* * * * 1", @dt)
    end
  end

  describe "Sunday weekday convention" do
    test "Sunday matches both 0 and 7 (POSIX standard)" do
      sunday = ~U[2026-06-07 00:00:00Z]
      assert Cron.matches?("* * * * 0", sunday)
      assert Cron.matches?("* * * * 7", sunday)
    end

    test "Saturday is 6" do
      saturday = ~U[2026-06-06 00:00:00Z]
      assert Cron.matches?("* * * * 6", saturday)
    end
  end

  describe "invalid expressions" do
    test "too few fields returns false" do
      refute Cron.matches?("* * * *", @dt)
    end

    test "too many fields returns false" do
      refute Cron.matches?("* * * * * *", @dt)
    end

    test "empty string returns false" do
      refute Cron.matches?("", @dt)
    end

    test "non-numeric literal returns false" do
      refute Cron.matches?("x * * * *", @dt)
    end
  end

  describe "common expressions" do
    test "every minute matches any time" do
      assert Cron.matches?("* * * * *", @dt)
    end

    test "every hour on the hour" do
      on_the_hour = ~U[2026-06-03 14:00:00Z]
      assert Cron.matches?("0 * * * *", on_the_hour)
      refute Cron.matches?("0 * * * *", @dt)
    end

    test "every 15 minutes" do
      assert Cron.matches?("*/15 * * * *", ~U[2026-06-03 14:00:00Z])
      assert Cron.matches?("*/15 * * * *", ~U[2026-06-03 14:15:00Z])
      assert Cron.matches?("*/15 * * * *", ~U[2026-06-03 14:30:00Z])
      assert Cron.matches?("*/15 * * * *", ~U[2026-06-03 14:45:00Z])
      refute Cron.matches?("*/15 * * * *", ~U[2026-06-03 14:07:00Z])
    end

    test "daily at midnight" do
      midnight = ~U[2026-06-03 00:00:00Z]
      assert Cron.matches?("0 0 * * *", midnight)
      refute Cron.matches?("0 0 * * *", @dt)
    end
  end

  describe "previous_run/2" do
    test "returns last fire time before now" do
      # expression fires at :00 every hour; now is 14:35, so last fired at 14:00
      assert %DateTime{hour: 14, minute: 0} = Cron.previous_run("0 * * * *", @dt)
    end

    test "returns nil for invalid expression" do
      assert nil == Cron.previous_run("not valid", @dt)
    end

    test "window active: fired within duration" do
      # expression fires daily at 02:00; duration 3600s (1h); now is 02:30 same day
      now = ~U[2026-06-03 02:30:00Z]
      last = Cron.previous_run("0 2 * * *", now)
      assert last != nil
      assert DateTime.diff(now, last, :second) < 3600
    end

    test "window inactive: fired outside duration" do
      # expression fires daily at 02:00; duration 3600s (1h); now is 04:00
      now = ~U[2026-06-03 04:00:00Z]
      last = Cron.previous_run("0 2 * * *", now)
      assert last != nil
      refute DateTime.diff(now, last, :second) < 3600
    end
  end
end
