defmodule Contexla.Applications.WebsiteHealth.PackageValidationTest do
  use ExUnit.Case, async: true

  alias Contexla.Applications.WebsiteHealth.Package

  describe "valid_base_url?/1 — URL validation (Group 4)" do
    # Valid
    test "https with hostname accepted" do
      assert Package.valid_base_url?("https://example.com") == true
    end

    test "http with hostname accepted" do
      assert Package.valid_base_url?("http://example.com") == true
    end

    test "https with path accepted" do
      assert Package.valid_base_url?("https://example.com/path") == true
    end

    test "subdomain accepted" do
      assert Package.valid_base_url?("https://sub.example.com") == true
    end

    test "fragment in URL accepted (host is present)" do
      assert Package.valid_base_url?("https://example.com#section") == true
    end

    # Invalid — no hostname
    test "https:// with no hostname rejected" do
      assert Package.valid_base_url?("https://") == false
    end

    test "http:// with no hostname rejected" do
      assert Package.valid_base_url?("http://") == false
    end

    # Invalid — wrong scheme
    test "ftp scheme rejected" do
      assert Package.valid_base_url?("ftp://example.com") == false
    end

    # Invalid — no scheme
    test "bare hostname without scheme rejected" do
      assert Package.valid_base_url?("example.com") == false
    end

    test "plain string rejected" do
      assert Package.valid_base_url?("not a url") == false
    end

    # Invalid — empty
    test "empty string rejected" do
      assert Package.valid_base_url?("") == false
    end

    test "whitespace-only string rejected" do
      assert Package.valid_base_url?("   ") == false
    end
  end
end
