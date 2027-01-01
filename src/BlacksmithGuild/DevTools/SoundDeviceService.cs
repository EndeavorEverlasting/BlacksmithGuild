using System;
using System.Collections.Generic;
using System.Globalization;
using System.Reflection;
using System.Text;
using TaleWorlds.Engine.Options;

namespace BlacksmithGuild.DevTools
{
    /// <summary>
    /// TBG console command for Bannerlord's own Sound Device.
    /// Entry points:
    ///   tbg.sound_device list
    ///   tbg.sound_device set &lt;index|name text&gt;
    /// Changes the live sound device while the game runs and saves the engine config.
    /// </summary>
    public static class SoundDeviceService
    {
        public const string ConsoleCommand = "tbg.sound_device";
        private static readonly string[] GenericTokens = { "speakers", "headphones", "headset", "microphone", "audio", "stereo", "output", "device", "usb" };

        public static string LastFailReason { get; private set; }

        public static bool IsConsoleCommand(string name)
        {
            return string.Equals(name, ConsoleCommand, StringComparison.OrdinalIgnoreCase);
        }

        public static bool TryRunFromArguments(List<string> arguments, string source, out string detail)
        {
            LastFailReason = null;
            try
            {
                var config = GetEngineConfigInterface();
                if (config == null)
                {
                    detail = "Bannerlord engine config interface is not available.";
                    LastFailReason = detail;
                    return false;
                }

                var count = InvokeInt(config, "GetSoundDeviceCount", null);
                var names = new List<string>();
                for (var i = 0; i < count; i++)
                {
                    string deviceName = null;
                    try { deviceName = InvokeString(config, "GetSoundDeviceName", new object[] { i }); }
                    catch { }
                    names.Add(deviceName ?? string.Empty);
                }

                var current = -1;
                try { current = InvokeInt(config, "GetCurrentSoundDeviceIndex", null); }
                catch { }

                var text = arguments == null || arguments.Count == 0
                    ? string.Empty
                    : string.Join(" ", arguments.ToArray()).Trim();

                if (text.Length == 0
                    || text.Equals("list", StringComparison.OrdinalIgnoreCase)
                    || text.Equals("status", StringComparison.OrdinalIgnoreCase))
                {
                    detail = BuildListMessage(names, current);
                    return true;
                }

                var selector = text;
                if (selector.StartsWith("set ", StringComparison.OrdinalIgnoreCase))
                {
                    selector = selector.Substring(4).Trim();
                }

                var index = -1;
                if (!int.TryParse(selector, NumberStyles.Integer, CultureInfo.InvariantCulture, out index))
                {
                    index = FindIndex(names, selector);
                    if (index < 0)
                    {
                        detail = $"Bannerlord has no unique sound device match for '{selector}'. {BuildListMessage(names, current)}";
                        LastFailReason = detail;
                        return false;
                    }
                }

                if (index < 0 || index >= count)
                {
                    detail = $"Sound device index {index} is out of range (0..{Math.Max(0, count - 1)}). {BuildListMessage(names, current)}";
                    LastFailReason = detail;
                    return false;
                }

                InvokeVoid(config, "SetSoundDevice", new object[] { index });

                var after = -1;
                try { after = InvokeInt(config, "GetCurrentSoundDeviceIndex", null); }
                catch { }

                var persistNote = string.Empty;
                try
                {
                    NativeOptions.SetConfig(NativeOptions.NativeOptionsType.SoundDevice, (float)index);
                    var save = NativeOptions.SaveConfig();
                    persistNote = " Saved engine config: " + save + ".";
                }
                catch (Exception ex)
                {
                    persistNote = " Engine config save skipped: " + ex.Message + ".";
                }

                if (after >= 0 && after != index)
                {
                    detail = $"Bannerlord did not keep sound device {index}. Current index is {after}. {BuildListMessage(names, after)}{persistNote}";
                    LastFailReason = detail;
                    return false;
                }

                detail = $"Bannerlord sound device set to {index}: {names[index]}. Current index={after}.{persistNote}";
                return true;
            }
            catch (Exception ex)
            {
                detail = "Sound device command failed: " + ex.Message;
                LastFailReason = detail;
                return false;
            }
        }

        private static object GetEngineConfigInterface()
        {
            var engineAssembly = typeof(NativeOptions).Assembly;
            var interfaceType = engineAssembly.GetType("TaleWorlds.Engine.EngineApplicationInterface");
            if (interfaceType == null)
            {
                return null;
            }

            var field = interfaceType.GetField("IConfig", BindingFlags.Static | BindingFlags.Public | BindingFlags.NonPublic);
            return field == null ? null : field.GetValue(null);
        }

        private static MethodInfo FindMethod(object target, string name)
        {
            var type = target.GetType();
            var method = type.GetMethod(name, BindingFlags.Instance | BindingFlags.Public | BindingFlags.NonPublic, null, Type.EmptyTypes, null);
            if (method != null)
            {
                return method;
            }

            // Explicit interface implementations are private names like "TaleWorlds.Engine.IConfig.GetSoundDeviceCount".
            foreach (var candidate in type.GetMethods(BindingFlags.Instance | BindingFlags.Public | BindingFlags.NonPublic))
            {
                if (candidate.Name == name || candidate.Name.EndsWith("." + name, StringComparison.Ordinal))
                {
                    if (candidate.GetParameters().Length == 0)
                    {
                        return candidate;
                    }
                }
            }
            return null;
        }

        private static MethodInfo FindMethod(object target, string name, int parameterCount)
        {
            foreach (var candidate in target.GetType().GetMethods(BindingFlags.Instance | BindingFlags.Public | BindingFlags.NonPublic))
            {
                if (candidate.Name != name && !candidate.Name.EndsWith("." + name, StringComparison.Ordinal))
                {
                    continue;
                }

                var parameters = candidate.GetParameters();
                if (parameters.Length == parameterCount && (parameterCount == 0 || parameters[0].ParameterType == typeof(int)))
                {
                    return candidate;
                }
            }
            return null;
        }

        private static int InvokeInt(object target, string name, object[] args)
        {
            var method = args == null || args.Length == 0 ? FindMethod(target, name) : FindMethod(target, name, args.Length);
            if (method == null)
            {
                throw new MissingMethodException(target.GetType().FullName, name);
            }
            return Convert.ToInt32(method.Invoke(target, args), CultureInfo.InvariantCulture);
        }

        private static string InvokeString(object target, string name, object[] args)
        {
            var method = FindMethod(target, name, args.Length);
            if (method == null)
            {
                throw new MissingMethodException(target.GetType().FullName, name);
            }
            return Convert.ToString(method.Invoke(target, args), CultureInfo.InvariantCulture);
        }

        private static void InvokeVoid(object target, string name, object[] args)
        {
            var method = FindMethod(target, name, args.Length);
            if (method == null)
            {
                throw new MissingMethodException(target.GetType().FullName, name);
            }
            method.Invoke(target, args);
        }

        private static string BuildListMessage(List<string> names, int current)
        {
            var builder = new StringBuilder();
            builder.Append("Bannerlord sound devices: count=");
            builder.Append(names.Count);
            builder.Append(", current=");
            builder.Append(current);
            for (var i = 0; i < names.Count; i++)
            {
                builder.Append("; ");
                builder.Append(i);
                builder.Append("=");
                builder.Append(names[i]);
            }
            return builder.ToString();
        }

        private static int FindIndex(List<string> names, string selector)
        {
            var wantedNormalized = Normalize(selector);
            if (wantedNormalized.Length == 0)
            {
                return -1;
            }

            var exact = new List<int>();
            var allTokenMatches = new List<int>();
            var distinctiveMatches = new List<int>();
            var selectorTokens = Tokenize(selector);
            var distinctiveTokens = new List<string>();
            foreach (var token in selectorTokens)
            {
                if (Array.IndexOf(GenericTokens, token) < 0)
                {
                    distinctiveTokens.Add(token);
                }
            }

            for (var i = 0; i < names.Count; i++)
            {
                var nameNormalized = Normalize(names[i]);
                if (nameNormalized.Length == 0)
                {
                    continue;
                }

                if (nameNormalized == wantedNormalized
                    || nameNormalized.IndexOf(wantedNormalized, StringComparison.Ordinal) >= 0
                    || wantedNormalized.IndexOf(nameNormalized, StringComparison.Ordinal) >= 0)
                {
                    exact.Add(i);
                }

                var nameTokens = Tokenize(names[i]);
                var allMatch = true;
                foreach (var token in selectorTokens)
                {
                    if (!nameTokens.Contains(token))
                    {
                        allMatch = false;
                        break;
                    }
                }
                if (allMatch)
                {
                    allTokenMatches.Add(i);
                }

                if (distinctiveTokens.Count > 0)
                {
                    var distinctiveMatch = true;
                    foreach (var token in distinctiveTokens)
                    {
                        if (!nameTokens.Contains(token))
                        {
                            distinctiveMatch = false;
                            break;
                        }
                    }
                    if (distinctiveMatch)
                    {
                        distinctiveMatches.Add(i);
                    }
                }
            }

            if (exact.Count == 1) return exact[0];
            if (allTokenMatches.Count == 1) return allTokenMatches[0];
            if (distinctiveMatches.Count == 1) return distinctiveMatches[0];

            // Last chance: one device name contains the whole selector text (spacing-insensitive).
            var compactSelector = wantedNormalized.Replace(" ", string.Empty);
            var compactMatches = new List<int>();
            for (var i = 0; i < names.Count; i++)
            {
                if (Normalize(names[i]).Replace(" ", string.Empty).IndexOf(compactSelector, StringComparison.Ordinal) >= 0)
                {
                    compactMatches.Add(i);
                }
            }
            return compactMatches.Count == 1 ? compactMatches[0] : -1;
        }

        private static string Normalize(string value)
        {
            if (string.IsNullOrEmpty(value))
            {
                return string.Empty;
            }

            var builder = new StringBuilder(value.Length);
            var lastSpace = true;
            foreach (var ch in value)
            {
                if (char.IsLetterOrDigit(ch))
                {
                    builder.Append(char.ToLowerInvariant(ch));
                    lastSpace = false;
                }
                else if (!lastSpace)
                {
                    builder.Append(' ');
                    lastSpace = true;
                }
            }
            return builder.ToString().Trim();
        }

        private static List<string> Tokenize(string value)
        {
            var tokens = new List<string>();
            foreach (var token in Normalize(value).Split(new[] { ' ' }, StringSplitOptions.RemoveEmptyEntries))
            {
                if (token.Length == 0)
                {
                    continue;
                }

                // "3-" numbering and pure digits are not useful name tokens.
                if (int.TryParse(token, NumberStyles.Integer, CultureInfo.InvariantCulture, out _))
                {
                    continue;
                }

                if (!tokens.Contains(token))
                {
                    tokens.Add(token);
                }
            }
            return tokens;
        }
    }
}
