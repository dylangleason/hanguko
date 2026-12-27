defmodule Hanguko.Content.Importer.LoaderTest do
  use ExUnit.Case, async: true

  alias Hanguko.Content.Importer.Loader

  @tag :tmp_dir
  test "returns error when no yaml files are found", %{tmp_dir: dir} do
    assert {:error, [msg]} = Loader.load_dir(dir)
    assert msg =~ "no content packs (*.yml) found in #{dir}"
  end

  @tag :tmp_dir
  test "loads and parses yaml files sorted by path", %{tmp_dir: dir} do
    b_path = Path.join(dir, "b.yml")
    a_path = Path.join(dir, "sub/a.yml")

    File.mkdir_p!(Path.dirname(a_path))
    File.write!(a_path, "deck:\n  slug: a\n")
    File.write!(b_path, "deck:\n  slug: b\n")

    assert {:ok, packs} = Loader.load_dir(dir)
    assert length(packs) == 2
    assert Enum.map(packs, & &1.file) == ["b.yml", "sub/a.yml"]
    assert Enum.map(packs, & &1.doc["deck"]["slug"]) == ["b", "a"]
  end

  @tag :tmp_dir
  test "formats parsing errors with line and column", %{tmp_dir: dir} do
    broken = Path.join(dir, "broken.yml")
    File.write!(broken, "deck: [unclosed")

    assert {:error, [error]} = Loader.load_dir(dir)
    assert error =~ "broken.yml:"
    assert error =~ "invalid YAML"
  end
end
