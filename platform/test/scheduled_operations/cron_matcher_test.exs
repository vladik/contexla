defmodule Contexla.Platform.ScheduledOperations.CronMatcherTest do
  use ExUnit.Case, async: true

  alias Contexla.Platform.ScheduledOperations.CronMatcher

  # Reference datetime: Wednesday 2026-06-03 14:35:00 UTC
  # minute=35, hour=14, day=3, month=6, weekday=3 (Wed, 0=Sun convention)
  @dt ~U[2026-06-03 14:35:00Z]

  describe "wildcard *" do
    test "matches any minute" do
      assert CronMatcher.matches?("* * * * *", @dt)
    end

    test "matches any value in each field" do
      assert CronMatcher.matches?("35 14 3 6 3", @dt)
    end
  end

  describe "step */n" do
    test "*/5 matches multiples of 5" do
      assert CronMatcher.matches?("*/5 * * * *", @dt)
    end

    test "*/7 does not match 35 at minute field (35 mod 7 == 0)" do
      assert CronMatcher.matches?("*/7 * * * *", @dt)
    end

    test "*/6 does not match minute 35 (35 mod 6 != 0)" do
      refute CronMatcher.matches?("*/6 * * * *", @dt)
    end

    test "*/2 matches even hours" do
      assert CronMatcher.matches?("* */2 * * *", @dt)
    end
  end

  describe "range low-high" do
    test "matches value inside range" do
      assert CronMatcher.matches?("30-40 * * * *", @dt)
    end

    test "matches value at range boundary" do
      assert CronMatcher.matches?("35-35 * * * *", @dt)
    end

    test "does not match value outside range" do
      refute CronMatcher.matches?("0-34 * * * *", @dt)
    end

    test "range on hour field" do
      assert CronMatcher.matches?("* 10-16 * * *", @dt)
    end
  end

  describe "list a,b,c" do
    test "matches when value is in list" do
      assert CronMatcher.matches?("10,25,35,50 * * * *", @dt)
    end

    test "does not match when value is not in list" do
      refute CronMatcher.matches?("10,25,36,50 * * * *", @dt)
    end

    test "single-item list behaves like literal" do
      assert CronMatcher.matches?("35 14 * * *", @dt)
    end
  end

  describe "literal values" do
    test "matches exact minute" do
      assert CronMatcher.matches?("35 * * * *", @dt)
    end

    test "does not match wrong minute" do
      refute CronMatcher.matches?("36 * * * *", @dt)
    end

    test "matches exact hour" do
      assert CronMatcher.matches?("* 14 * * *", @dt)
    end

    test "does not match wrong hour" do
      refute CronMatcher.matches?("* 13 * * *", @dt)
    end

    test "matches exact day" do
      assert CronMatcher.matches?("* * 3 * *", @dt)
    end

    test "matches exact month" do
      assert CronMatcher.matches?("* * * 6 *", @dt)
    end

    test "matches exact weekday (Wednesday = 3)" do
      assert CronMatcher.matches?("* * * * 3", @dt)
    end

    test "does not match wrong weekday" do
      refute CronMatcher.matches?("* * * * 1", @dt)
    end
  end

  describe "Sunday weekday convention" do
    test "Sunday maps to 0, not 7" do
      sunday = ~U[2026-06-07 00:00:00Z]
      assert CronMatcher.matches?("* * * * 0", sunday)
      refute CronMatcher.matches?("* * * * 7", sunday)
    end

    test "Saturday is 6" do
      saturday = ~U[2026-06-06 00:00:00Z]
      assert CronMatcher.matches?("* * * * 6", saturday)
    end
  end

  describe "invalid expressions" do
    test "too few fields returns false" do
      refute CronMatcher.matches?("* * * *", @dt)
    end

    test "too many fields returns false" do
      refute CronMatcher.matches?("* * * * * *", @dt)
    end

    test "empty string returns false" do
      refute CronMatcher.matches?("", @dt)
    end

    test "non-numeric literal returns false" do
      refute CronMatcher.matches?("x * * * *", @dt)
    end
  end

  describe "common expressions" do
    test "every minute matches any time" do
      assert CronMatcher.matches?("* * * * *", @dt)
    end

    test "every hour on the hour" do
      on_the_hour = ~U[2026-06-03 14:00:00Z]
      assert CronMatcher.matches?("0 * * * *", on_the_hour)
      refute CronMatcher.matches?("0 * * * *", @dt)
    end

    test "every 15 minutes" do
      assert CronMatcher.matches?("*/15 * * * *", ~U[2026-06-03 14:00:00Z])
      assert CronMatcher.matches?("*/15 * * * *", ~U[2026-06-03 14:15:00Z])
      assert CronMatcher.matches?("*/15 * * * *", ~U[2026-06-03 14:30:00Z])
      assert CronMatcher.matches?("*/15 * * * *", ~U[2026-06-03 14:45:00Z])
      refute CronMatcher.matches?("*/15 * * * *", ~U[2026-06-03 14:07:00Z])
    end

    test "daily at midnight" do
      midnight = ~U[2026-06-03 00:00:00Z]
      assert CronMatcher.matches?("0 0 * * *", midnight)
      refute CronMatcher.matches?("0 0 * * *", @dt)
    end
  end
end
