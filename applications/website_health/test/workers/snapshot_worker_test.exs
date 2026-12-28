defmodule Contexla.Applications.WebsiteHealth.Workers.SnapshotWorkerTest do
  use ExUnit.Case, async: true

  alias Contexla.Applications.WebsiteHealth.Workers.SnapshotWorker
  alias Contexla.Applications.WebsiteHealth.Package

  describe "compute_link_hash/1" do
    test "produces deterministic sha256 from href values" do
      links = [
        %{"href" => "https://a.com/", "text" => "A"},
        %{"href" => "https://b.com/", "text" => "B"}
      ]

      assert SnapshotWorker.compute_link_hash(links) == SnapshotWorker.compute_link_hash(links)
      assert String.starts_with?(SnapshotWorker.compute_link_hash(links), "sha256:")
    end

    test "is order-independent" do
      links1 = [%{"href" => "https://a.com/"}, %{"href" => "https://b.com/"}]
      links2 = [%{"href" => "https://b.com/"}, %{"href" => "https://a.com/"}]
      assert SnapshotWorker.compute_link_hash(links1) == SnapshotWorker.compute_link_hash(links2)
    end

    test "ignores text field, hashes only hrefs" do
      links1 = [%{"href" => "https://a.com/", "text" => "click here"}]
      links2 = [%{"href" => "https://a.com/", "text" => "different text"}]
      assert SnapshotWorker.compute_link_hash(links1) == SnapshotWorker.compute_link_hash(links2)
    end

    test "empty list returns a sha256 prefix hash" do
      result = SnapshotWorker.compute_link_hash([])
      assert String.starts_with?(result, "sha256:")
    end

    test "does not hash map inspect strings" do
      links = [%{"href" => "https://a.com/"}]
      hash = SnapshotWorker.compute_link_hash(links)
      refute String.contains?(hash, "%{")
    end

    test "produces different hashes for different link sets" do
      links1 = [%{"href" => "https://a.com/"}]
      links2 = [%{"href" => "https://b.com/"}]
      refute SnapshotWorker.compute_link_hash(links1) == SnapshotWorker.compute_link_hash(links2)
    end

    test "handles atom-keyed href maps" do
      links = [%{href: "https://a.com/"}]
      hash = SnapshotWorker.compute_link_hash(links)
      assert String.starts_with?(hash, "sha256:")
      refute String.contains?(hash, "%{")
    end

    test "deduplicates identical hrefs" do
      links_once = [%{"href" => "https://a.com/"}]
      links_twice = [%{"href" => "https://a.com/"}, %{"href" => "https://a.com/"}]

      assert SnapshotWorker.compute_link_hash(links_once) ==
               SnapshotWorker.compute_link_hash(links_twice)
    end
  end

  describe "extract_metrics/1" do
    test "includes artifact_errors from output in evidence" do
      output = %{
        "assertion_results" => [],
        "artifact_errors" => %{"inspected_links" => "storage_failed"}
      }

      {_verdict, _response_time, evidence} = SnapshotWorker.extract_metrics({:ok, output})
      assert evidence["artifact_errors"] == %{"inspected_links" => "storage_failed"}
    end

    test "artifact_errors defaults to empty map when not present" do
      output = %{"assertion_results" => []}
      {_verdict, _response_time, evidence} = SnapshotWorker.extract_metrics({:ok, output})
      assert evidence["artifact_errors"] == %{}
    end

    test "failed assertions produce :failed health verdict" do
      output = %{
        "assertion_results" => [%{"type" => "content_hash", "passed" => false}]
      }

      {verdict, _response_time, _evidence} = SnapshotWorker.extract_metrics({:ok, output})
      assert verdict == :failed
    end

    test "all passing assertions produce :healthy verdict" do
      output = %{
        "assertion_results" => [%{"type" => "content_hash", "passed" => true}]
      }

      {verdict, _response_time, _evidence} = SnapshotWorker.extract_metrics({:ok, output})
      assert verdict == :healthy
    end
  end

  describe "build_baseline_from_check_result/4 — visual_regression" do
    test "returns screenshot_artifact_required when no screenshot artifact_id in evidence" do
      check_result = %{
        evidence: %{
          "assertion_results" => [
            %{
              "type" => "visual_regression",
              "current_hash" => "sha256:abc123",
              "selector" => nil
            }
          ],
          "artifacts" => %{}
        }
      }

      assert {:error, :screenshot_artifact_required} =
               Package.build_baseline_from_check_result(
                 "visual_regression",
                 nil,
                 check_result,
                 nil
               )
    end

    test "returns missing_hash when current_hash is nil" do
      check_result = %{
        evidence: %{
          "assertion_results" => [
            %{"type" => "visual_regression", "current_hash" => nil, "selector" => nil}
          ],
          "artifacts" => %{"screenshot" => %{"id" => "some-id"}}
        }
      }

      assert {:error, :missing_hash} =
               Package.build_baseline_from_check_result(
                 "visual_regression",
                 nil,
                 check_result,
                 nil
               )
    end

    test "returns evidence_not_found when check_type does not match any assertion_result" do
      check_result = %{
        evidence: %{
          "assertion_results" => [
            %{"type" => "content_hash", "current_hash" => "sha256:abc", "selector" => nil}
          ]
        }
      }

      assert {:error, :evidence_not_found} =
               Package.build_baseline_from_check_result(
                 "visual_regression",
                 nil,
                 check_result,
                 nil
               )
    end

    test "visual_regression: nil artifact_id in evidence returns screenshot_artifact_required" do
      # The function reads screenshot_id from evidence["artifacts"]["screenshot"]["id"],
      # not from assertion_result["artifact_id"]. Both nil and absent produce the same guard.
      check_result = %{
        evidence: %{
          "assertion_results" => [
            %{
              "type" => "visual_regression",
              "passed" => false,
              "current_hash" => "sha256:abc123",
              "selector" => nil
            }
          ]
        }
      }

      assert {:error, :screenshot_artifact_required} =
               Package.build_baseline_from_check_result(
                 "visual_regression",
                 nil,
                 check_result,
                 nil
               )
    end

    # screenshot_hash_mismatch requires Runtime.get_artifact with a live artifact — covered
    # by S3 integration tests (tagged :s3), not exercisable in pure unit tests.

    test "link_set_changed baseline accepted without artifact" do
      check_result = %{
        evidence: %{
          "assertion_results" => [
            %{"type" => "link_set_changed", "current_hash" => "sha256:def456", "selector" => nil}
          ]
        }
      }

      assert {:ok, baseline} =
               Package.build_baseline_from_check_result(
                 "link_set_changed",
                 nil,
                 check_result,
                 nil
               )

      assert baseline.baseline_hash == "sha256:def456"
    end
  end
end
