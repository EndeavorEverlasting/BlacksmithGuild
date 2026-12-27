using System;
using System.Collections.Generic;

namespace BlacksmithGuild.DevTools.Reporting
{
    /// <summary>
    /// Renders a visible in-game receipt through the repository's native console artwork:
    /// ReportFormatter's gold cert header, ReportColors lines, and green footer.
    /// Emitted to the Bannerlord in-game message feed from inbox-driven mutations.
    /// </summary>
    public static class NativeConsoleReceipt
    {
        public static void EmitCert(string title, string source, IEnumerable<string> lines, bool passed)
        {
            try
            {
                var formatter = ReportFormatter.BeginCertReport(title, source, "receipt");
                if (lines != null)
                {
                    foreach (var line in lines)
                    {
                        if (!string.IsNullOrEmpty(line))
                        {
                            formatter.SummaryLine(line, ReportLineStyle.Info);
                        }
                    }
                }

                var marker = passed ? "[PASS]" : "[FAIL]";
                var verdict = $"{marker} receipt: {source} {title} — {DateTime.Now:yyyy-MM-dd HH:mm:ss}";
                formatter.SummaryLine(verdict, passed ? ReportLineStyle.Buy : ReportLineStyle.Blocked);
                formatter.EndReport(emitInGame: true, emitToFile: true);
            }
            catch
            {
                // A receipt must never break the live mutation that already succeeded.
            }
        }
    }
}
