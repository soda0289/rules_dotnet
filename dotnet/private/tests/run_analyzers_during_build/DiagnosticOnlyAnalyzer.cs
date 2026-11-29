using System.Collections.Immutable;
using Microsoft.CodeAnalysis;
using Microsoft.CodeAnalysis.Diagnostics;

namespace RunAnalyzersDuringBuildTest
{
    [DiagnosticAnalyzer(LanguageNames.CSharp)]
    public sealed class DiagnosticOnlyAnalyzer : DiagnosticAnalyzer
    {
        private static readonly DiagnosticDescriptor Rule = new DiagnosticDescriptor(
            id: "DIAG001",
            title: "Forbidden method name",
            messageFormat: "Method '{0}' is forbidden when diagnostic analyzers run",
            category: "Testing",
            defaultSeverity: DiagnosticSeverity.Error,
            isEnabledByDefault: true);

        public override ImmutableArray<DiagnosticDescriptor> SupportedDiagnostics =>
            ImmutableArray.CreateRange(new[] { Rule });

        public override void Initialize(AnalysisContext context)
        {
            context.ConfigureGeneratedCodeAnalysis(GeneratedCodeAnalysisFlags.None);
            context.EnableConcurrentExecution();
            context.RegisterCodeBlockAction(_ => { });
            context.RegisterSymbolAction(
                symbolContext =>
                {
                    if (symbolContext.Symbol.Name == "TriggerDiagnosticAnalyzerError")
                    {
                        symbolContext.ReportDiagnostic(
                            Diagnostic.Create(
                                Rule,
                                symbolContext.Symbol.Locations[0],
                                symbolContext.Symbol.Name));
                    }
                },
                SymbolKind.Method);
        }
    }
}
