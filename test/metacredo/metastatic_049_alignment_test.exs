defmodule MetaCredo.Metastatic049AlignmentTest do
  @moduledoc """
  Regression tests for alignment with Metastatic 0.49.0 (52-type MetaAST
  consolidation and C++, Java, Dart, Agda, SQL, Ruby, JS/TS adapter updates).
  """

  use ExUnit.Case, async: true

  alias MetaCredo.Analysis.Complexity.{
    Cognitive,
    Cyclomatic,
    FunctionMetrics,
    Halstead,
    LoC,
    Nesting
  }

  alias MetaCredo.Analysis.{Complexity, Purity}
  alias MetaCredo.Check.Design.TagScan
  alias MetaCredo.Check.Readability.{ModuleDoc, ModuleNames}
  alias MetaCredo.Check.Utils, as: CheckUtils
  alias MetaCredo.CheckCase
  alias Metastatic.Document

  describe "CheckUtils.call_arguments/2 with Metastatic 0.45+ callee metadata" do
    test "preserves leading member_access argument when :callee is in metadata" do
      arg =
        {:function_call, [name: "member_access", computed: false],
         [{:variable, [], "profile"}, {:variable, [], "password"}]}

      meta = [
        name: "console.log",
        callee: {:function_call, [name: "member_access"], []}
      ]

      assert CheckUtils.call_arguments(meta, [arg]) == [arg]
    end
  end

  describe "CheckUtils.strip_position/1" do
    test "strips end_line, end_col, column, and start_col metadata recursively" do
      a =
        {:variable, [line: 2, col: 16, end_line: 2, end_col: 25, scope: :local], "completed"}

      b =
        {:variable, [line: 2, col: 28, end_line: 2, end_col: 37, scope: :local], "completed"}

      assert CheckUtils.strip_position(a) == CheckUtils.strip_position(b)
      assert CheckUtils.strip_position(a) == {:variable, [scope: :local], "completed"}
    end
  end

  describe "language support for Dart, Java, C++, Agda, SQL" do
    test "naming_convention/1 classifies Dart and Java as camelCase" do
      assert CheckUtils.naming_convention(:dart) == :camel_case
      assert CheckUtils.naming_convention(:java) == :camel_case
      assert CheckUtils.conventional_name?("buildWidget", :dart)
      assert CheckUtils.conventional_name?("getUserById", :java)
    end

    test "TagScan extracts comments for C++, Java, Dart, Agda, and SQL" do
      assert TagScan.comment_text("int x = 1; // TODO: optimize", :cpp) == "TODO: optimize"
      assert TagScan.comment_text("var x = 1; // FIXME: null", :java) == "FIXME: null"
      assert TagScan.comment_text("final x = 1; // TODO: widget", :dart) == "TODO: widget"
      assert TagScan.comment_text("x = 1 -- TODO: prove", :agda) == "TODO: prove"
      assert TagScan.comment_text("SELECT 1 -- TODO: index", :sql) == "TODO: index"
    end

    test "nameless_container?/1 recognizes Dart root CompilationUnit" do
      dart_unit = [container_type: :module, name: "", module: "", language: :dart]
      dart_class = [container_type: :class, name: "myWidget", language: :dart]

      assert CheckUtils.dart_compilation_unit?(dart_unit)
      assert CheckUtils.nameless_container?(dart_unit)
      refute CheckUtils.nameless_container?(dart_class)
    end

    test "ModuleDoc and ModuleNames skip Dart CompilationUnit but still check Dart classes" do
      ast =
        {:container, [container_type: :module, name: "", module: "", language: :dart, line: 1],
         [
           {:container, [container_type: :class, name: "badWidget", language: :dart, line: 3], []}
         ]}

      sf = CheckCase.source_file_from_ast(ast, filename: "lib/widget.dart", language: :dart)

      doc_issues = ModuleDoc.run(sf, [])
      assert length(doc_issues) == 1
      assert hd(doc_issues).trigger == "badWidget"

      name_issues = ModuleNames.run(sf, [])
      assert length(name_issues) == 1
      assert hd(name_issues).trigger == "badWidget"
    end
  end

  describe "Metastatic 0.49.0 consolidated MetaAST nodes in analyzers" do
    test "exception_handling with :match_arm catch clauses increases nesting and cognitive complexity" do
      inner_if =
        {:conditional, [],
         [
           {:variable, [], "err"},
           {:early_return, [kind: :return], []}
         ]}

      catch_arm = {:match_arm, [clause_type: :catch, pattern: {:variable, [], "err"}], [inner_if]}

      ast =
        {:exception_handling, [],
         [
           {:literal, [subtype: :integer], 1},
           [catch_arm],
           nil
         ]}

      # try (+1) -> catch match_arm (+1) -> inner_if (+1) => nesting depth 2
      assert Nesting.calculate(ast) >= 2
      # base 1 + 1 catch + 1 conditional = 3
      assert Cyclomatic.calculate(ast) == 3
      # try (+1) + inner_if at nesting 1 (+2) = 3
      assert Cognitive.calculate(ast) >= 3
      assert LoC.calculate(ast).logical >= 3
      assert FunctionMetrics.calculate(ast).return_points == 1
    end

    test "multi-child container and :export wrapper are traversed for complexity metrics" do
      fn_body =
        {:block, [],
         [
           {:conditional, [],
            [
              {:variable, [], "ok"},
              {:early_return, [kind: :return], [{:literal, [subtype: :integer], 1}]}
            ]},
           {:early_return, [kind: :return], [{:literal, [subtype: :integer], 0}]}
         ]}

      exported_fn =
        {:export, [export_type: :named],
         [
           {:function_def, [name: "compute", params: [], arity: 0], [fn_body]}
         ]}

      container =
        {:container, [container_type: :impl, name: "Foo"],
         [
           exported_fn,
           {:function_def, [name: "helper", params: [], arity: 0],
            [{:literal, [subtype: :integer], 42}]}
         ]}

      doc = Document.new(container, :typescript)
      {:ok, result} = Complexity.analyze(doc)

      assert result.cyclomatic >= 2
      assert result.max_nesting >= 1
      fn_names = Enum.map(result.per_function, & &1.name)
      assert "compute" in fn_names
      assert "helper" in fn_names
      compute_metrics = Enum.find(result.per_function, &(&1.name == "compute"))
      assert compute_metrics.cognitive >= 1
    end

    test "multi-arg :yield, :spread, :labeled, :string_interpolation, and :async_operation walk cleanly" do
      ast =
        {:block, [],
         [
           {:labeled, [label: "outer"],
            [
              {:yield, [kind: :yield], [{:variable, [], "a"}, {:variable, [], "b"}]}
            ]},
           {:async_operation, [op_type: :await],
            [
              {:function_call, [name: "fetch"],
               [
                 {:string_interpolation, [style: :template_string],
                  [{:literal, [subtype: :string], "https://"}, {:variable, [], "host"}]},
                 {:spread, [kind: :splat], [{:variable, [], "opts"}]}
               ]}
            ]}
         ]}

      halstead = Halstead.calculate(ast)
      assert halstead.total_operators > 0
      assert halstead.total_operands > 0
      assert LoC.calculate(ast).logical >= 2

      {:ok, purity} = Purity.analyze(Document.new(ast, :ruby))
      refute purity.pure?
    end
  end

  describe "CheckCase integration" do
    test "assert_no_issues helper works on clean Dart class" do
      ast =
        {:container, [container_type: :module, name: "", module: "", language: :dart, line: 1],
         [
           {:container, [container_type: :class, name: "UserCard", language: :dart, line: 3],
            [{:comment, [comment_kind: :doc], "Renders a user card."}]}
         ]}

      sf = CheckCase.source_file_from_ast(ast, filename: "lib/user_card.dart", language: :dart)
      CheckCase.assert_no_issues(ModuleDoc.run(sf, []))
      CheckCase.assert_no_issues(ModuleNames.run(sf, []))
    end
  end
end
