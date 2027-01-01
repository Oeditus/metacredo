defmodule MetaCredo.Check.Observability.MissingTelemetryForExternalHttpTest do
  use MetaCredo.CheckCase, async: true

  alias MetaCredo.Check.Observability.MissingTelemetryForExternalHttp

  test "returns an empty list for leaf AST nodes" do
    assert {:ok, sf} = SourceFile.parse("y\n", "outside.ex", :elixir)
    assert [] = MissingTelemetryForExternalHttp.run(sf, [])
  end

  test "returns an empty list when root is a telemetry call" do
    assert {:ok, sf} = SourceFile.parse(":telemetry.execute([:a], %{}, %{})\n", "t.ex", :elixir)
    assert [] = MissingTelemetryForExternalHttp.run(sf, [])
  end

  test "reports uninstrumented HTTP calls nested inside functions and skips telemetry-wrapped calls" do
    source = """
    defmodule Client do
      def uninstrumented(url) do
        HTTPoison.get!(url)
      end

      def instrumented(url) do
        :telemetry.span([:client, :get], %{}, fn ->
          {HTTPoison.get!(url), %{}}
        end)
      end
    end
    """

    assert {:ok, sf} = SourceFile.parse(source, "client.ex", :elixir)
    assert [issue] = MissingTelemetryForExternalHttp.run(sf, [])
    assert issue.trigger == "HTTPoison.get!"
    assert issue.line_no == 3
  end
end
