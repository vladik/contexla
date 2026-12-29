defmodule Contexla.Cli.ValidateTest do
  use ExUnit.Case, async: true

  alias Contexla.Cli.Validate

  describe "parse_database_url/1" do
    test "parses ecto:// URL with port" do
      assert {:ok, opts} = Validate.parse_database_url("ecto://user:pass@host:5432/mydb")
      assert opts[:hostname] == "host"
      assert opts[:database] == "mydb"
      assert opts[:username] == "user"
      assert opts[:password] == "pass"
      assert opts[:port] == 5432
    end

    test "parses postgres:// URL without port" do
      assert {:ok, opts} = Validate.parse_database_url("postgres://user@localhost/mydb")
      assert opts[:hostname] == "localhost"
      assert opts[:database] == "mydb"
      assert opts[:username] == "user"
      refute Keyword.has_key?(opts, :port)
    end

    test "parses URL without credentials" do
      assert {:ok, opts} = Validate.parse_database_url("ecto://localhost/mydb")
      assert opts[:hostname] == "localhost"
      assert opts[:database] == "mydb"
      assert opts[:username] == nil
      assert opts[:password] == nil
    end

    test "returns error for URL with no path" do
      assert {:error, _} = Validate.parse_database_url("ecto://localhost")
    end

    test "returns error for URL with no host" do
      assert {:error, _} = Validate.parse_database_url("not-a-url")
    end

    test "returns error for empty string" do
      assert {:error, _} = Validate.parse_database_url("")
    end
  end

  describe "check_postgresql/1" do
    test "returns database_url_not_set for missing config key" do
      assert {:error, :database_url_not_set} = Validate.check_postgresql(%{})
    end

    test "returns database_url_not_set for nil URL" do
      assert {:error, :database_url_not_set} = Validate.check_postgresql(%{database_url: nil})
    end

    test "returns invalid_database_url for malformed URL" do
      result = Validate.check_postgresql(%{database_url: "not-a-url"})
      assert match?({:error, {:invalid_database_url, _}}, result)
    end

    test "returns a Postgrex error for unreachable host" do
      result =
        Validate.check_postgresql(%{
          database_url: "ecto://user:pass@nonexistent.invalid:5432/db"
        })

      assert match?({:error, {:connection_failed, _}}, result) or
               match?({:error, {:query_failed, _}}, result)
    end
  end

  describe "check_s3/1" do
    test "returns s3_config_incomplete when endpoint is missing" do
      assert {:error, :s3_config_incomplete} = Validate.check_s3(%{})
    end

    test "returns s3_config_incomplete when bucket is missing" do
      assert {:error, :s3_config_incomplete} =
               Validate.check_s3(%{artifacts_endpoint: "http://localhost:18333"})
    end

    test "returns s3_config_incomplete when endpoint is nil" do
      assert {:error, :s3_config_incomplete} =
               Validate.check_s3(%{artifacts_endpoint: nil, artifacts_bucket: "test"})
    end
  end

  describe "check_database_state/1" do
    test "returns database_url_not_set for empty config" do
      assert {:error, :database_url_not_set} = Validate.check_database_state(%{})
    end

    test "returns invalid_database_url for malformed URL" do
      result = Validate.check_database_state(%{database_url: "not-a-url"})
      assert match?({:error, {:invalid_database_url, _}}, result)
    end

    test "returns connection_failed or query_failed for unreachable host" do
      result =
        Validate.check_database_state(%{
          database_url: "ecto://user:pass@nonexistent.invalid:5432/db"
        })

      assert match?({:error, {:connection_failed, _}}, result) or
               match?({:error, {:query_failed, _}}, result)
    end
  end

  describe "check_bucket_state/1" do
    test "returns s3_config_incomplete for empty config" do
      assert {:error, :s3_config_incomplete} = Validate.check_bucket_state(%{})
    end

    test "returns s3_config_incomplete when endpoint is nil" do
      assert {:error, :s3_config_incomplete} =
               Validate.check_bucket_state(%{
                 artifacts_endpoint: nil,
                 artifacts_bucket: "test"
               })
    end

    test "returns s3_config_incomplete when bucket is missing" do
      assert {:error, :s3_config_incomplete} =
               Validate.check_bucket_state(%{artifacts_endpoint: "http://localhost:18333"})
    end
  end
end
