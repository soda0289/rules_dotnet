using NUnit.Framework;

namespace RunAnalyzersDuringBuildTest
{
    [TestFixture]
    public sealed class RuntimeTests
    {
        [Test]
        public void SkipAnalyzersDuringBuildStillRunsSourceGenerators()
        {
            Assert.That(
                SkipAnalyzersSubject.TriggerDiagnosticAnalyzerError(),
                Is.EqualTo("public-from-generator"));
        }

        [Test]
        public void InternalsRefOnlyCompileSkipsCodeBlockAnalyzersAndRunsGenerators()
        {
            Assert.That(InternalsSubject.PublicValue, Is.EqualTo("public-from-generator"));
            Assert.That(InternalsSubject.InternalValue, Is.EqualTo("internal-from-generator"));
        }
    }
}
