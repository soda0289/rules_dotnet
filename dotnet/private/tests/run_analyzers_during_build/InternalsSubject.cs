namespace RunAnalyzersDuringBuildTest
{
    public static partial class InternalsSubject
    {
        public static string PublicValue
        {
            get
            {
                return GeneratedPublic();
            }
        }

        internal static string InternalValue => GeneratedInternal();
    }
}
