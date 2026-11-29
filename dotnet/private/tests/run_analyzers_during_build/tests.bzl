"Tests for `run_analyzers_during_build`, `is_source_generator`, and generator classification."

load("@bazel_skylib//lib:unittest.bzl", "analysistest", "asserts")
load("//dotnet:defs.bzl", "csharp_library", "csharp_nunit_test")
load("//dotnet/private/tests:utils.bzl", "only_action")

def _analyzer_basenames(action):
    return [
        arg[len("/analyzer:"):].strip('"').replace("\\", "/").split("/")[-1]
        for arg in action.argv
        if arg.startswith("/analyzer:")
    ]

def _input_basenames(action):
    return [f.basename for f in action.inputs.to_list()]

def _assert_generators_only(env, action, label):
    asserts.true(
        env,
        "/skipanalyzers+" in action.argv,
        "Expected /skipanalyzers+ in {} argv: {}".format(label, action.argv),
    )
    analyzers = _analyzer_basenames(action)
    inputs = _input_basenames(action)

    # Workspace and targeting-pack source generators remain present.
    for expected_gen in [
        "workspace_generator.dll",
        "Microsoft.AspNetCore.App.SourceGenerators.dll",
        "System.Text.Json.SourceGeneration.dll",
    ]:
        asserts.true(
            env,
            expected_gen in analyzers,
            "Expected generator {} in {} /analyzer: args: {}".format(expected_gen, label, analyzers),
        )
        asserts.true(
            env,
            expected_gen in inputs,
            "Expected generator {} in {} action inputs".format(expected_gen, label),
        )

    # Pure diagnostic analyzers (workspace, NuGet, and targeting-pack) are omitted.
    for unexpected_diag in [
        "diagnostic_only_analyzer.dll",
        "Microsoft.CodeAnalysis.Analyzers.dll",
        "Microsoft.CodeAnalysis.CSharp.Analyzers.dll",
        "Microsoft.AspNetCore.App.Analyzers.dll",
        "Microsoft.AspNetCore.App.CodeFixes.dll",
        "Microsoft.NET.Sdk.Analyzers.dll",
    ]:
        asserts.false(
            env,
            unexpected_diag in analyzers,
            "Expected diagnostic analyzer {} omitted from {} /analyzer: args: {}".format(unexpected_diag, label, analyzers),
        )
        asserts.false(
            env,
            unexpected_diag in inputs,
            "Expected diagnostic analyzer {} omitted from {} action inputs".format(unexpected_diag, label),
        )

def _assert_full_analyzers(env, action, label):
    asserts.false(
        env,
        "/skipanalyzers+" in action.argv,
        "Expected /skipanalyzers+ omitted from {} argv: {}".format(label, action.argv),
    )
    analyzers = _analyzer_basenames(action)
    for expected in [
        "workspace_generator.dll",
        "diagnostic_only_analyzer.dll",
        "Microsoft.CodeAnalysis.CSharp.Analyzers.dll",
        "Microsoft.AspNetCore.App.Analyzers.dll",
    ]:
        asserts.true(
            env,
            expected in analyzers,
            "Expected {} in {} /analyzer: args: {}".format(expected, label, analyzers),
        )

def _skip_analyzers_during_build_test_impl(ctx):
    env = analysistest.begin(ctx)
    action = only_action(env, "CSharpCompile")
    _assert_generators_only(env, action, "skip_analyzers")
    asserts.false(
        env,
        any([a.startswith("/analyzerconfig:") for a in action.argv]),
        "Expected SDK globalconfig omitted when diagnostic analyzers are skipped: {}".format(action.argv),
    )
    return analysistest.end(env)

skip_analyzers_during_build_test = analysistest.make(
    _skip_analyzers_during_build_test_impl,
)

global_flag_skip_analyzers_test = analysistest.make(
    _skip_analyzers_during_build_test_impl,
    config_settings = {
        str(Label("//dotnet/settings:run_analyzers_during_build")): False,
    },
)

def _full_analyzers_under_disabled_flag_test_impl(ctx):
    env = analysistest.begin(ctx)
    action = only_action(env, "CSharpCompile")
    _assert_full_analyzers(env, action, "override_true")
    return analysistest.end(env)

target_override_enables_analyzers_test = analysistest.make(
    _full_analyzers_under_disabled_flag_test_impl,
    config_settings = {
        str(Label("//dotnet/settings:run_analyzers_during_build")): False,
    },
)

def _internals_ref_only_generators_only_test_impl(ctx):
    env = analysistest.begin(ctx)
    compile_actions = [
        a
        for a in analysistest.target_actions(env)
        if a.mnemonic == "CSharpCompile"
    ]
    asserts.equals(env, 2, len(compile_actions))

    dll_actions = [a for a in compile_actions if "/refonly" not in a.argv]
    ref_actions = [a for a in compile_actions if "/refonly" in a.argv]
    asserts.equals(env, 1, len(dll_actions))
    asserts.equals(env, 1, len(ref_actions))

    _assert_full_analyzers(env, dll_actions[0], "primary_dll")
    _assert_generators_only(env, ref_actions[0], "public_refonly")
    return analysistest.end(env)

internals_ref_only_generators_only_test = analysistest.make(
    _internals_ref_only_generators_only_test_impl,
    config_settings = {
        str(Label("//dotnet/settings:run_analyzers_during_build")): True,
    },
)

# buildifier: disable=function-docstring
# buildifier: disable=unnamed-macro
def run_analyzers_during_build_tests():
    csharp_library(
        name = "workspace_generator",
        srcs = ["Generator.cs"],
        is_source_generator = "true",
        target_frameworks = ["netstandard2.0"],
        deps = [
            "@paket.rules_dotnet_dev_nuget_packages//microsoft.codeanalysis.common",
            "@paket.rules_dotnet_dev_nuget_packages//microsoft.codeanalysis.csharp",
        ],
    )

    csharp_library(
        name = "diagnostic_only_analyzer",
        srcs = ["DiagnosticOnlyAnalyzer.cs"],
        is_analyzer = True,
        is_language_specific_analyzer = True,
        is_source_generator = "false",
        target_frameworks = ["netstandard2.0"],
        deps = [
            "@paket.rules_dotnet_dev_nuget_packages//microsoft.codeanalysis.common",
            "@paket.rules_dotnet_dev_nuget_packages//microsoft.codeanalysis.csharp",
            "@paket.rules_dotnet_dev_nuget_packages//system.collections.immutable",
        ],
    )

    csharp_library(
        name = "skip_analyzers_lib",
        srcs = ["SkipAnalyzersSubject.cs"],
        enable_net_analyzers = "true",
        enforce_code_style_in_build = "true",
        project_sdk = "web",
        run_analyzers_during_build = "false",
        target_frameworks = ["net10.0"],
        deps = [
            ":diagnostic_only_analyzer",
            ":workspace_generator",
            "@paket.rules_dotnet_dev_nuget_packages//microsoft.codeanalysis.analyzers",
        ],
    )

    skip_analyzers_during_build_test(
        name = "skip_analyzers_during_build_test",
        target_under_test = ":skip_analyzers_lib",
    )

    csharp_library(
        name = "default_analyzers_lib",
        srcs = ["InternalsSubject.cs"],
        enable_net_analyzers = "true",
        project_sdk = "web",
        tags = ["manual"],
        target_frameworks = ["net10.0"],
        deps = [
            ":diagnostic_only_analyzer",
            ":workspace_generator",
            "@paket.rules_dotnet_dev_nuget_packages//microsoft.codeanalysis.analyzers",
        ],
    )

    global_flag_skip_analyzers_test(
        name = "global_flag_skip_analyzers_test",
        target_under_test = ":default_analyzers_lib",
    )

    csharp_library(
        name = "explicit_analyzers_lib",
        srcs = ["InternalsSubject.cs"],
        project_sdk = "web",
        run_analyzers_during_build = "true",
        tags = ["manual"],
        target_frameworks = ["net10.0"],
        deps = [
            ":diagnostic_only_analyzer",
            ":workspace_generator",
            "@paket.rules_dotnet_dev_nuget_packages//microsoft.codeanalysis.analyzers",
        ],
    )

    target_override_enables_analyzers_test(
        name = "target_override_enables_analyzers_test",
        target_under_test = ":explicit_analyzers_lib",
    )

    csharp_library(
        name = "ivt_lib",
        srcs = ["InternalsSubject.cs"],
        internals_visible_to = ["runtime_test"],
        project_sdk = "web",
        target_frameworks = ["net10.0"],
        deps = [
            ":diagnostic_only_analyzer",
            ":workspace_generator",
            "@paket.rules_dotnet_dev_nuget_packages//microsoft.codeanalysis.analyzers",
        ],
    )

    internals_ref_only_generators_only_test(
        name = "internals_ref_only_generators_only_test",
        target_under_test = ":ivt_lib",
    )

    csharp_nunit_test(
        name = "runtime_test",
        srcs = ["RuntimeTests.cs"],
        target_frameworks = ["net10.0"],
        deps = [
            ":ivt_lib",
            ":skip_analyzers_lib",
        ],
    )
