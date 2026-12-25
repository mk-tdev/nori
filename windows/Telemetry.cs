using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Management;
using System.Net.NetworkInformation;
using System.Runtime.InteropServices;
using System.Threading.Tasks;

namespace Nori.Windows
{
    public sealed class Reading
    {
        public DateTime At { get; set; }
        public double? Cpu { get; set; }
        public CpuTemperature Temperature { get; set; }
        public string ProcessorName { get; set; }
        public Metric[] Cores { get; set; }
        public ulong TotalMemory { get; set; }
        public ulong FreeMemory { get; set; }
        public ulong Committed { get; set; }
        public ulong CommitLimit { get; set; }
        public string MemoryState { get; set; }
        public ProcessReading[] Processes { get; set; }
        public NetworkReading[] Network { get; set; }
        public GraphicsAdapter[] Adapters { get; set; }
        public string GraphicsSource { get; set; }
        public double? Gpu { get; set; }
        public DriveReading[] Drives { get; set; }
        public string Power { get; set; }
        public int? Battery { get; set; }
        public int? BatterySeconds { get; set; }
        public double? BatteryWatts { get; set; }
        public TimeSpan Uptime { get; set; }
        public double Span { get; set; }
    }

    public sealed class Metric
    {
        public string Name { get; set; }
        public double Value { get; set; }
    }

    public sealed class ProcessReading
    {
        public int Id { get; set; }
        public string Name { get; set; }
        public long Bytes { get; set; }
        public double? Cpu { get; set; }
    }

    public sealed class NetworkReading
    {
        public string Name { get; set; }
        public string Type { get; set; }
        public double? Download { get; set; }
        public double? Upload { get; set; }
    }

    public sealed class DriveReading
    {
        public string Name { get; set; }
        public ulong Total { get; set; }
        public ulong Free { get; set; }
    }

    public sealed class CacheReading
    {
        public long Bytes { get; set; }
        public string Status { get; set; }
    }

    public sealed class Sampler
    {
        [StructLayout(LayoutKind.Sequential)]
        private struct MemoryStatus
        {
            public uint Length, Load;
            public ulong Total, Available, TotalPageFile, AvailablePageFile, TotalVirtual, AvailableVirtual, Extended;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct PerformanceInfo
        {
            public uint Length;
            public UIntPtr CommitTotal, CommitLimit, CommitPeak, PhysicalTotal, PhysicalAvailable;
            public UIntPtr SystemCache, KernelTotal, KernelPaged, KernelNonpaged, PageSize;
            public uint Handles, Processes, Threads;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct PowerStatus
        {
            public byte Ac, Flags, Percent, Saver;
            public uint Remaining, Full;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct BatteryState
        {
            public byte OnAC, Present, Charging, Discharging, Spare0, Spare1, Spare2, Tag;
            public uint MaximumCapacity, RemainingCapacity;
            public int Rate;
            public uint EstimatedTime, Alert1, Alert2;
        }

        [DllImport("kernel32.dll")] private static extern bool GlobalMemoryStatusEx(ref MemoryStatus value);
        [DllImport("psapi.dll")] private static extern bool GetPerformanceInfo(ref PerformanceInfo value, uint length);
        [DllImport("kernel32.dll")] private static extern bool GetSystemPowerStatus(out PowerStatus value);
        [DllImport("kernel32.dll")] private static extern bool GetSystemTimes(out long idle, out long kernel, out long user);
        [DllImport("kernel32.dll")] private static extern IntPtr CreateMemoryResourceNotification(int type);
        [DllImport("kernel32.dll")] private static extern bool QueryMemoryResourceNotification(IntPtr handle, out bool state);
        [DllImport("kernel32.dll")] private static extern bool CloseHandle(IntPtr handle);
        [DllImport("kernel32.dll")] private static extern ulong GetTickCount64();
        [DllImport("kernel32.dll")] private static extern uint SetThreadExecutionState(uint flags);
        [DllImport("powrprof.dll")] private static extern uint CallNtPowerInformation(
            int level, IntPtr input, uint inputSize, out BatteryState output, uint outputSize);

        private Stopwatch clock = Stopwatch.StartNew();
        private double lastSample = -1;
        private long lastIdle, lastTotal;
        private Dictionary<int, Tuple<long, TimeSpan>> processTimes = new Dictionary<int, Tuple<long, TimeSpan>>();
        private Dictionary<string, Tuple<long, long>> networkTimes = new Dictionary<string, Tuple<long, long>>();
        private GraphicsAdapter[] adapters = new GraphicsAdapter[0];
        private readonly GraphicsCounters graphics = new GraphicsCounters();
        private DateTime adapterRefresh = DateTime.MinValue;
        private string processorName;
        private readonly TemperatureProvider temperature;

        public Sampler(string sensorDirectory) { temperature = new TemperatureProvider(sensorDirectory); }

        public Task<Reading> ReadAsync()
        {
            return Task.Run(() => Read());
        }

        public static bool KeepAwake(bool enabled)
        {
            return SetThreadExecutionState(enabled ? 0x80000001u : 0x80000000u) != 0;
        }

        private Reading Read()
        {
            double now = clock.Elapsed.TotalSeconds;
            double span = lastSample < 0 ? 0 : now - lastSample;
            lastSample = now;
            var sample = new Reading { At = DateTime.Now, Span = span, Uptime = TimeSpan.FromMilliseconds(GetTickCount64()) };

            long idle, kernel, user;
            if (GetSystemTimes(out idle, out kernel, out user))
            {
                long total = kernel + user;
                if (span > 0 && span <= 8 && total > lastTotal)
                    sample.Cpu = Math.Max(0, Math.Min(100, 100.0 * (1 - (double)(idle - lastIdle) / (total - lastTotal))));
                lastIdle = idle;
                lastTotal = total;
            }

            sample.Cores = Query("SELECT Name, PercentProcessorTime FROM Win32_PerfFormattedData_PerfOS_Processor", row =>
                new Metric { Name = Text(row, "Name"), Value = Number(row, "PercentProcessorTime") })
                .Where(core => core.Name != "_Total").OrderBy(core => CoreIndex(core.Name)).ToArray();
            if (processorName == null)
                processorName = String.Join(" / ", Query("SELECT Name FROM Win32_Processor", row => Text(row, "Name")).Distinct());
            sample.ProcessorName = processorName;
            sample.Temperature = temperature.Read();

            var memory = new MemoryStatus { Length = (uint)Marshal.SizeOf(typeof(MemoryStatus)) };
            if (GlobalMemoryStatusEx(ref memory))
            {
                sample.TotalMemory = memory.Total;
                sample.FreeMemory = memory.Available;
            }
            var performance = new PerformanceInfo { Length = (uint)Marshal.SizeOf(typeof(PerformanceInfo)) };
            if (GetPerformanceInfo(ref performance, performance.Length))
            {
                sample.Committed = performance.CommitTotal.ToUInt64() * performance.PageSize.ToUInt64();
                sample.CommitLimit = performance.CommitLimit.ToUInt64() * performance.PageSize.ToUInt64();
            }
            sample.MemoryState = MemoryState();
            sample.Processes = ReadProcesses(span);
            sample.Network = ReadNetwork(span);
            sample.Drives = ReadDrives();

            if (sample.At >= adapterRefresh)
            {
                adapters = GraphicsCounters.Adapters();
                adapterRefresh = sample.At.AddMinutes(1);
            }
            sample.Adapters = graphics.Read(adapters, sample.Processes,
                () => Query("SELECT Name, UtilizationPercentage FROM Win32_PerfFormattedData_GPUPerformanceCounters_GPUEngine",
                    row => new Metric { Name = Text(row, "Name"), Value = Number(row, "UtilizationPercentage") }),
                () => GraphicsMemory("DedicatedUsage"),
                () => GraphicsMemory("SharedUsage"));
            sample.GraphicsSource = graphics.Source;
            sample.Gpu = sample.Adapters.Select(adapter => adapter.Utilization).Max();

            PowerStatus power;
            sample.Power = "Power source unavailable";
            if (GetSystemPowerStatus(out power))
            {
                sample.Power = power.Ac == 1 ? "Plugged in" : power.Ac == 0 ? "On battery" : "Power source unavailable";
                if (power.Flags != 255 && (power.Flags & 128) == 0)
                {
                    if (power.Percent <= 100) sample.Battery = power.Percent;
                    if (power.Ac == 1 && (power.Flags & 8) != 0) sample.Power = "Charging";
                    if (power.Remaining <= int.MaxValue) sample.BatterySeconds = (int)power.Remaining;
                }
                else if (power.Flags == 128) sample.Power += " / no battery detected";
            }
            BatteryState battery;
            const int systemBatteryState = 5;
            if (CallNtPowerInformation(systemBatteryState, IntPtr.Zero, 0, out battery,
                    (uint)Marshal.SizeOf(typeof(BatteryState))) == 0 &&
                battery.Present != 0 && battery.Rate != int.MinValue && battery.Rate != int.MaxValue &&
                (battery.Rate != 0 || (battery.Charging == 0 && battery.Discharging == 0)))
                sample.BatteryWatts = battery.Rate / 1000.0;
            return sample;
        }

        private static int CoreIndex(string name)
        {
            int index;
            return int.TryParse(name, out index) ? index : int.MaxValue;
        }

        private static string MemoryState()
        {
            IntPtr handle = CreateMemoryResourceNotification(0);
            if (handle == IntPtr.Zero) return "Unavailable";
            try
            {
                bool low;
                return QueryMemoryResourceNotification(handle, out low)
                    ? (low ? "Low physical memory" : "No low-memory signal") : "Unavailable";
            }
            finally { CloseHandle(handle); }
        }

        private ProcessReading[] ReadProcesses(double span)
        {
            var readings = new List<ProcessReading>();
            var next = new Dictionary<int, Tuple<long, TimeSpan>>();
            foreach (Process process in Process.GetProcesses())
            using (process)
            {
                try
                {
                    var reading = new ProcessReading { Id = process.Id, Name = process.ProcessName, Bytes = process.WorkingSet64 };
                    if (process.Id == 0) continue;
                    readings.Add(reading);
                    long started = process.StartTime.Ticks;
                    TimeSpan cpu = process.TotalProcessorTime;
                    Tuple<long, TimeSpan> earlier;
                    if (span > 0 && span <= 8 && processTimes.TryGetValue(process.Id, out earlier) &&
                        earlier.Item1 == started && cpu >= earlier.Item2)
                        reading.Cpu = 100 * (cpu - earlier.Item2).TotalSeconds / span;
                    next[process.Id] = Tuple.Create(started, cpu);
                }
                catch (System.ComponentModel.Win32Exception) { }
                catch (InvalidOperationException) { }
            }
            processTimes = next;
            return readings.ToArray();
        }

        private NetworkReading[] ReadNetwork(double span)
        {
            var readings = new List<NetworkReading>();
            var next = new Dictionary<string, Tuple<long, long>>();
            foreach (var adapter in NetworkInterface.GetAllNetworkInterfaces())
            {
                if (adapter.OperationalStatus != OperationalStatus.Up || adapter.NetworkInterfaceType == NetworkInterfaceType.Loopback)
                    continue;
                var reading = new NetworkReading { Name = adapter.Name, Type = adapter.NetworkInterfaceType.ToString() };
                readings.Add(reading);
                try
                {
                    var stats = adapter.GetIPStatistics();
                    Tuple<long, long> earlier;
                    if (span > 0 && span <= 8 && networkTimes.TryGetValue(adapter.Id, out earlier))
                    {
                        if (stats.BytesReceived >= earlier.Item1) reading.Download = (stats.BytesReceived - earlier.Item1) / span;
                        if (stats.BytesSent >= earlier.Item2) reading.Upload = (stats.BytesSent - earlier.Item2) / span;
                    }
                    next[adapter.Id] = Tuple.Create(stats.BytesReceived, stats.BytesSent);
                }
                catch (NetworkInformationException) { }
            }
            networkTimes = next;
            return readings.ToArray();
        }

        private static DriveReading[] ReadDrives()
        {
            var volumes = new List<DriveReading>();
            foreach (var drive in DriveInfo.GetDrives())
            {
                try
                {
                    if (drive.DriveType != DriveType.Fixed || !drive.IsReady) continue;
                    volumes.Add(new DriveReading { Name = drive.Name, Total = (ulong)drive.TotalSize, Free = (ulong)drive.AvailableFreeSpace });
                }
                catch (IOException) { }
                catch (UnauthorizedAccessException) { }
            }
            return volumes.ToArray();
        }

        private static string Text(ManagementBaseObject row, string name) { return Convert.ToString(row[name]); }
        private static double Number(ManagementBaseObject row, string name) { return Convert.ToDouble(row[name]); }

        private static Metric[] GraphicsMemory(string field)
        {
            return Query("SELECT Name, " + field + " FROM Win32_PerfFormattedData_GPUPerformanceCounters_GPUAdapterMemory",
                row => new Metric { Name = Text(row, "Name"), Value = Number(row, field) });
        }

        private static T[] Query<T>(string query, Func<ManagementBaseObject, T> map)
        {
            try
            {
                using (var search = new ManagementObjectSearcher("root\\cimv2", query,
                    new EnumerationOptions { Timeout = TimeSpan.FromSeconds(1), ReturnImmediately = true }))
                using (var results = search.Get())
                {
                    return results.Cast<ManagementBaseObject>().Select(row =>
                    {
                        using (row) return map(row);
                    }).ToArray();
                }
            }
            catch (ManagementException) { return new T[0]; }
            catch (UnauthorizedAccessException) { return new T[0]; }
            catch (COMException) { return new T[0]; }
        }

        public static Task<CacheReading[]> ScanAsync(string[] paths)
        {
            return Task.Run(() => paths.Select(ScanCache).ToArray());
        }

        private static CacheReading ScanCache(string path)
        {
            var reading = new CacheReading { Status = "Measured" };
            var pending = new Stack<string>();
            pending.Push(path);
            var elapsed = Stopwatch.StartNew();
            while (pending.Count != 0)
            {
                var current = pending.Pop();
                try
                {
                    if ((File.GetAttributes(current) & FileAttributes.ReparsePoint) != 0)
                    {
                        reading.Status = "Links skipped";
                        continue;
                    }
                    foreach (var file in Directory.EnumerateFiles(current))
                    {
                        var entry = new FileInfo(file);
                        if ((entry.Attributes & FileAttributes.ReparsePoint) == 0) reading.Bytes += entry.Length;
                        if (elapsed.Elapsed.TotalSeconds >= 4) break;
                    }
                    foreach (var directory in Directory.EnumerateDirectories(current)) pending.Push(directory);
                }
                catch (DirectoryNotFoundException) { reading.Status = current == path ? "Not present" : "Partial"; }
                catch (FileNotFoundException) { reading.Status = current == path ? "Not present" : "Partial"; }
                catch (IOException) { reading.Status = "Partial"; }
                catch (UnauthorizedAccessException) { reading.Status = "Partial"; }
                if (elapsed.Elapsed.TotalSeconds >= 4)
                {
                    reading.Status = "Partial / time limit";
                    break;
                }
            }
            return reading;
        }

        public static Task<string> DockerAsync(string executable)
        {
            return Task.Run(() =>
            {
                var start = new ProcessStartInfo(executable,
                    "-H npipe:////./pipe/docker_engine stats --no-stream --format \"{{json .}}\"")
                { UseShellExecute = false, CreateNoWindow = true, RedirectStandardOutput = true, RedirectStandardError = true };
                foreach (string key in new[] { "DOCKER_CONTEXT", "DOCKER_HOST", "DOCKER_TLS_VERIFY", "DOCKER_TLS", "DOCKER_CERT_PATH" })
                    start.EnvironmentVariables.Remove(key);
                using (var process = Process.Start(start))
                {
                    var stdout = process.StandardOutput.ReadToEndAsync();
                    var stderr = process.StandardError.ReadToEndAsync();
                    if (!process.WaitForExit(5500))
                    {
                        try { process.Kill(); } catch (InvalidOperationException) { }
                        throw new TimeoutException("The local Docker engine did not respond.");
                    }
                    if (process.ExitCode != 0)
                    {
                        string message = stderr.GetAwaiter().GetResult().Trim();
                        throw new InvalidOperationException(message.Length == 0 ? "The local Docker engine is unavailable." : message);
                    }
                    return stdout.GetAwaiter().GetResult();
                }
            });
        }
    }
}
