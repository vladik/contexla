defmodule Contexla.Applications.WebsiteHealth.Workers.RunWorkerTest do
  use ExUnit.Case, async: true

  alias Contexla.Applications.WebsiteHealth.Workers.RunWorker

  describe "effective_browser_profiles/1 — Fix D: monitoring mode" do
    test "explicit browser_profile_ids take precedence" do
      monitor = %{browser_profile_ids: ["prof-1", "prof-2"], execution_config: %{}}
      assert RunWorker.effective_browser_profiles(monitor) == ["prof-1", "prof-2"]
    end

    test "execution_config mode:browser with no profiles returns [nil]" do
      monitor = %{browser_profile_ids: [], execution_config: %{"mode" => "browser"}}
      assert RunWorker.effective_browser_profiles(monitor) == [nil]
    end

    test "execution_config mode:browser with no profiles struct form returns [nil]" do
      monitor = %{browser_profile_ids: nil, execution_config: %{"mode" => "browser"}}
      assert RunWorker.effective_browser_profiles(monitor) == [nil]
    end

    test "no profiles and no browser mode returns [] (HTTP-only)" do
      monitor = %{browser_profile_ids: [], execution_config: %{}}
      assert RunWorker.effective_browser_profiles(monitor) == []
    end

    test "nil browser_profile_ids and no browser mode returns [] (HTTP-only)" do
      monitor = %{browser_profile_ids: nil, execution_config: nil}
      assert RunWorker.effective_browser_profiles(monitor) == []
    end

    test "explicit profiles override browser mode" do
      monitor = %{
        browser_profile_ids: ["prof-1"],
        execution_config: %{"mode" => "browser"}
      }

      assert RunWorker.effective_browser_profiles(monitor) == ["prof-1"]
    end

    test "execution_config mode:http returns [] even with profiles" do
      monitor = %{
        browser_profile_ids: [],
        execution_config: %{"mode" => "http"}
      }

      assert RunWorker.effective_browser_profiles(monitor) == []
    end
  end
end
