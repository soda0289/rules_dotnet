namespace Coverage
{
    public static class Lib
    {
        public static int TripleThenDouble(int x) => Scale(x);

        private static int Scale(int x, ScaleMode mode = ScaleMode.Default) =>
            mode == ScaleMode.Double ? Lib2.Triple(x) * 4 : Lib2.Triple(x) * 2;
    }
}
