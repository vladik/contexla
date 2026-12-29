defmodule Contexla.Cli.WizardTest do
  use ExUnit.Case, async: true

  describe "key format expectations" do
    test "valid secret_key_base is 128 lowercase hex chars" do
      valid_key = String.duplicate("a", 128)
      assert String.length(valid_key) == 128
      assert valid_key =~ ~r/^[0-9a-f]{128}$/
    end

    test "valid encryption key is base64-encoded 32 bytes" do
      key = :crypto.strong_rand_bytes(32) |> Base.encode64()
      assert {:ok, decoded} = Base.decode64(key)
      assert byte_size(decoded) == 32
    end
  end

  describe "run_from_file/1" do
    test "returns 1 when file does not exist" do
      result = Contexla.Cli.Wizard.run_from_file("/nonexistent/path/.env.contexla")
      assert result == 1
    end

    test "returns 1 when file is missing required fields" do
      path = System.tmp_dir!() |> Path.join("wizard_test_#{System.unique_integer()}.env")
      File.write!(path, "PORT=4100\n")
      result = Contexla.Cli.Wizard.run_from_file(path)
      assert result == 1
      File.rm(path)
    end

    test "returns 1 when file has partial config missing S3 fields" do
      path = System.tmp_dir!() |> Path.join("wizard_test_#{System.unique_integer()}.env")

      File.write!(path, """
      DATABASE_URL=ecto://user:pass@localhost/db
      PORT=4100
      """)

      result = Contexla.Cli.Wizard.run_from_file(path)
      assert result == 1
      File.rm(path)
    end
  end

  describe "run_from_file/1 — CONTEXLA_CONFIG_MODE" do
    test "returns 1 when CONTEXLA_CONFIG_MODE is missing" do
      path = System.tmp_dir!() |> Path.join("wizard_test_#{System.unique_integer()}.env")

      File.write!(path, """
      DATABASE_URL=ecto://user:pass@localhost/db
      CONTEXLA_ARTIFACTS_ENDPOINT=http://localhost:9000
      CONTEXLA_ARTIFACTS_BUCKET=test
      CONTEXLA_ARTIFACTS_ACCESS_KEY_ID=key
      CONTEXLA_ARTIFACTS_SECRET_ACCESS_KEY=secret
      PORT=4100
      """)

      result = Contexla.Cli.Wizard.run_from_file(path)
      assert result == 1
      File.rm(path)
    end

    test "returns 1 when CONTEXLA_CONFIG_MODE is invalid" do
      path = System.tmp_dir!() |> Path.join("wizard_test_#{System.unique_integer()}.env")

      File.write!(path, """
      CONTEXLA_CONFIG_MODE=deploy
      DATABASE_URL=ecto://user:pass@localhost/db
      CONTEXLA_ARTIFACTS_ENDPOINT=http://localhost:9000
      CONTEXLA_ARTIFACTS_BUCKET=test
      CONTEXLA_ARTIFACTS_ACCESS_KEY_ID=key
      CONTEXLA_ARTIFACTS_SECRET_ACCESS_KEY=secret
      PORT=4100
      """)

      result = Contexla.Cli.Wizard.run_from_file(path)
      assert result == 1
      File.rm(path)
    end
  end

  describe "run_upgrade_from_file/1" do
    test "returns 1 when file does not exist" do
      result = Contexla.Cli.Wizard.run_upgrade_from_file("/nonexistent/path/.env.contexla")
      assert result == 1
    end

    test "returns 1 when file is missing DATABASE_URL" do
      path = System.tmp_dir!() |> Path.join("upgrade_test_#{System.unique_integer()}.env")
      File.write!(path, "PORT=4100\n")
      result = Contexla.Cli.Wizard.run_upgrade_from_file(path)
      assert result == 1
      File.rm(path)
    end
  end

  describe "run_upgrade_from_file/1 — CONTEXLA_BACKUP_ACKNOWLEDGED" do
    test "returns 1 when CONTEXLA_BACKUP_ACKNOWLEDGED is missing" do
      path = System.tmp_dir!() |> Path.join("upgrade_ack_test_#{System.unique_integer()}.env")

      File.write!(path, """
      DATABASE_URL=ecto://user:pass@localhost/db
      PORT=4100
      """)

      result = Contexla.Cli.Wizard.run_upgrade_from_file(path)
      assert result == 1
      File.rm(path)
    end

    test "returns 1 when CONTEXLA_BACKUP_ACKNOWLEDGED is not 'true'" do
      path = System.tmp_dir!() |> Path.join("upgrade_ack_test_#{System.unique_integer()}.env")

      File.write!(path, """
      DATABASE_URL=ecto://user:pass@localhost/db
      CONTEXLA_BACKUP_ACKNOWLEDGED=yes
      PORT=4100
      """)

      result = Contexla.Cli.Wizard.run_upgrade_from_file(path)
      assert result == 1
      File.rm(path)
    end

    test "returns 1 when CONTEXLA_MAINTENANCE_ACKNOWLEDGED is missing" do
      path = System.tmp_dir!() |> Path.join("upgrade_maint_test_#{System.unique_integer()}.env")

      File.write!(path, """
      DATABASE_URL=ecto://user:pass@localhost/db
      CONTEXLA_BACKUP_ACKNOWLEDGED=true
      PORT=4100
      """)

      result = Contexla.Cli.Wizard.run_upgrade_from_file(path)
      assert result == 1
      File.rm(path)
    end
  end
end
