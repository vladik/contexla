defmodule Contexla.Applications.WebsiteHealth.Workers.SnapshotWorkerTest do
  use ExUnit.Case, async: true

  alias Contexla.Applications.WebsiteHealth.Workers.SnapshotWorker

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
end
