using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.IO;
using System.Text;
using System.Threading;
using TaleWorlds.Library;

namespace BlacksmithGuild
{
    /// <summary>
    /// Non-blocking log writer. Gameplay threads enqueue lines; one background thread
    /// appends them to disk in batches and rotates the main log at 32 MB. This removes
    /// the synchronous File.AppendAllText stall from every gameplay tick.
    /// </summary>
    public static class GuildLog
    {
        private const long MaxLogBytes = 32L * 1024 * 1024;
        private const int MaxQueuedLines = 20000;
        private static readonly string LogPath =
            Path.Combine(BasePath.Name, "BlacksmithGuild_Phase1.log");
        private static readonly ConcurrentQueue<QueuedLine> Queue = new ConcurrentQueue<QueuedLine>();
        private static readonly SemaphoreSlim Signal = new SemaphoreSlim(0);
        private static readonly object WriterLock = new object();
        private static bool _workerStarted;
        private static int _dropped;
        private static int _dropNoticeAt = 1000;

        private sealed class QueuedLine
        {
            public string Path;
            public string Text;
        }

        static GuildLog()
        {
            try
            {
                AppDomain.CurrentDomain.ProcessExit += (sender, args) => FlushNow(500);
            }
            catch
            {
            }
        }

        public static void Display(string message, bool showInGame = true, Color? color = null)
        {
            WriteToFile(message);

            if (showInGame)
            {
                if (color.HasValue)
                {
                    InformationManager.DisplayMessage(new InformationMessage(message, color.Value));
                }
                else
                {
                    InformationManager.DisplayMessage(new InformationMessage(message));
                }
            }
        }

        public static void Info(string message, bool showInGame = true)
        {
            WriteToFile(message);

            if (showInGame)
            {
                InformationManager.DisplayMessage(
                    new InformationMessage($"BlacksmithGuild: {message}")
                );
            }
        }

        public static void EnqueueFileLine(string path, string line)
        {
            if (string.IsNullOrEmpty(path) || line == null)
            {
                return;
            }

            EnsureWorker();
            if (Queue.Count > MaxQueuedLines)
            {
                var dropped = Interlocked.Increment(ref _dropped);
                if (dropped >= _dropNoticeAt)
                {
                    Interlocked.Exchange(ref _dropNoticeAt, _dropNoticeAt + 1000);
                    Queue.Enqueue(new QueuedLine
                    {
                        Path = LogPath,
                        Text = $"[{DateTime.Now:yyyy-MM-dd HH:mm:ss}] [GuildLog] dropped {dropped} log line(s) to protect memory{Environment.NewLine}"
                    });
                }

                return;
            }

            Queue.Enqueue(new QueuedLine { Path = path, Text = line });
            try
            {
                Signal.Release();
            }
            catch
            {
            }
        }

        private static void WriteToFile(string message)
        {
            EnqueueFileLine(
                LogPath,
                $"[{DateTime.Now:yyyy-MM-dd HH:mm:ss}] {message}{Environment.NewLine}");
        }

        private static void EnsureWorker()
        {
            if (_workerStarted)
            {
                return;
            }

            lock (WriterLock)
            {
                if (_workerStarted)
                {
                    return;
                }

                _workerStarted = true;
                var thread = new Thread(WorkerLoop)
                {
                    IsBackground = true,
                    Name = "TBGAsyncLog"
                };
                thread.Start();
            }
        }

        private static void WorkerLoop()
        {
            while (true)
            {
                try
                {
                    Signal.Wait(150);
                }
                catch
                {
                }

                DrainQueue();
            }
        }

        private static void FlushNow(int timeoutMs)
        {
            DrainQueue();
        }

        private static void DrainQueue()
        {
            lock (WriterLock)
            {
                var writers = new Dictionary<string, StreamWriter>(StringComparer.OrdinalIgnoreCase);
                try
                {
                    var wroteAny = false;
                    var lineCount = 0;
                    while (Queue.TryDequeue(out var item))
                    {
                        if (item == null || string.IsNullOrEmpty(item.Path))
                        {
                            continue;
                        }

                        try
                        {
                            var dir = Path.GetDirectoryName(item.Path);
                            if (!string.IsNullOrEmpty(dir) && !Directory.Exists(dir))
                            {
                                Directory.CreateDirectory(dir);
                            }

                            if (!writers.TryGetValue(item.Path, out var writer))
                            {
                                RotateMainLogIfNeeded(item.Path);
                                writer = new StreamWriter(
                                    new FileStream(item.Path, FileMode.Append, FileAccess.Write, FileShare.ReadWrite),
                                    new UTF8Encoding(false));
                                writers[item.Path] = writer;
                            }

                            writer.Write(item.Text);
                            wroteAny = true;
                            lineCount++;
                            if (lineCount >= 200)
                            {
                                FlushWriters(writers);
                                lineCount = 0;
                            }
                        }
                        catch
                        {
                        }
                    }

                    if (wroteAny)
                    {
                        FlushWriters(writers);
                    }
                }
                catch
                {
                }
                finally
                {
                    foreach (var writer in writers.Values)
                    {
                        try
                        {
                            writer.Dispose();
                        }
                        catch
                        {
                        }
                    }
                }
            }
        }

        private static void FlushWriters(Dictionary<string, StreamWriter> writers)
        {
            foreach (var writer in writers.Values)
            {
                try
                {
                    writer.Flush();
                }
                catch
                {
                }
            }
        }

        private static void RotateMainLogIfNeeded(string path)
        {
            try
            {
                if (!string.Equals(path, LogPath, StringComparison.OrdinalIgnoreCase))
                {
                    return;
                }

                var info = new FileInfo(path);
                if (!info.Exists || info.Length < MaxLogBytes)
                {
                    return;
                }

                var oldPath = path + ".old";
                if (File.Exists(oldPath))
                {
                    File.Delete(oldPath);
                }

                File.Move(path, oldPath);
            }
            catch
            {
            }
        }
    }
}
