using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text.RegularExpressions;
using Microsoft.Win32.SafeHandles;

namespace Nori.Windows
{
    public sealed class GraphicsAdapter
    {
        public string Id { get; set; }
        public string Name { get; set; }
        public bool? Integrated { get; set; }
        public double? Utilization { get; set; }
        public double? DedicatedBytes { get; set; }
        public double? SharedBytes { get; set; }
        public Metric[] Engines { get; set; }
        public Metric[] Processes { get; set; }
    }

    internal sealed class GraphicsCounters
    {
        private const uint MoreData = 0x800007d2;
        private const uint FormatDouble = 0x200;
        private readonly PdhQuery query;
        private readonly IntPtr engine;
        private readonly IntPtr dedicated;
        private readonly IntPtr shared;
        internal string Source { get; private set; }

        private sealed class PdhQuery : SafeHandleZeroOrMinusOneIsInvalid
        {
            private PdhQuery() : base(true) { }
            protected override bool ReleaseHandle() { return PdhCloseQuery(handle) == 0; }
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct CounterValue
        {
            internal uint Status;
            internal double Value;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct CounterItem
        {
            internal IntPtr Name;
            internal CounterValue Formatted;
        }

        [DllImport("pdh.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
        private static extern uint PdhOpenQueryW(string source, IntPtr data, out PdhQuery query);

        [DllImport("pdh.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
        private static extern uint PdhAddEnglishCounterW(PdhQuery query, string path, IntPtr data, out IntPtr counter);

        [DllImport("pdh.dll")] private static extern uint PdhCollectQueryData(PdhQuery query);
        [DllImport("pdh.dll")] private static extern uint PdhCloseQuery(IntPtr query);

        [DllImport("pdh.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
        private static extern uint PdhGetFormattedCounterArrayW(IntPtr counter, uint format, ref uint size, out uint count, IntPtr items);

        [DllImport("dxcore.dll", ExactSpelling = true)]
        private static extern int DXCoreCreateAdapterFactory(ref Guid iid, out IntPtr factory);

        [UnmanagedFunctionPointer(CallingConvention.StdCall)]
        private delegate int CreateList(IntPtr self, uint count, ref Guid attribute, ref Guid iid, out IntPtr list);
        [UnmanagedFunctionPointer(CallingConvention.StdCall)]
        private delegate uint AdapterCount(IntPtr self);
        [UnmanagedFunctionPointer(CallingConvention.StdCall)]
        private delegate int GetAdapter(IntPtr self, uint index, ref Guid iid, out IntPtr adapter);
        [UnmanagedFunctionPointer(CallingConvention.StdCall)]
        private delegate int ReadProperty(IntPtr self, uint property, UIntPtr bytes, IntPtr result);
        [UnmanagedFunctionPointer(CallingConvention.StdCall)]
        private delegate int PropertySize(IntPtr self, uint property, out UIntPtr bytes);

        private static readonly Regex EngineName = new Regex(
            @"^pid_(?<pid>\d+)_(?<id>luid_0x[0-9a-f]+_0x[0-9a-f]+)_phys_(?<physical>\d+)_eng_(?<engine>\d+)_engtype_(?<type>[^#]*)",
            RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);

        internal GraphicsCounters()
        {
            if (PdhOpenQueryW(null, IntPtr.Zero, out query) != 0) return;
            PdhAddEnglishCounterW(query, @"\GPU Engine(*)\Utilization Percentage", IntPtr.Zero, out engine);
            PdhAddEnglishCounterW(query, @"\GPU Adapter Memory(*)\Dedicated Usage", IntPtr.Zero, out dedicated);
            PdhAddEnglishCounterW(query, @"\GPU Adapter Memory(*)\Shared Usage", IntPtr.Zero, out shared);
        }

        internal GraphicsAdapter[] Read(GraphicsAdapter[] adapters, ProcessReading[] processes,
            Func<Metric[]> backupEngines, Func<Metric[]> backupDedicated, Func<Metric[]> backupShared)
        {
            bool collected = query != null && !query.IsInvalid && PdhCollectQueryData(query) == 0;
            Metric[] engines = collected ? Values(engine) : new Metric[0];
            Metric[] dedicatedUsage = collected ? Values(dedicated) : new Metric[0];
            Metric[] sharedUsage = collected ? Values(shared) : new Metric[0];
            Source = "Performance counters";
            if (engines.Length == 0)
            {
                engines = backupEngines();
                Source = engines.Length > 0 ? "WMI performance counters" : "Engine counters unavailable";
            }
            if (dedicatedUsage.Length == 0) dedicatedUsage = backupDedicated();
            if (sharedUsage.Length == 0) sharedUsage = backupShared();

            var parsed = (from metric in engines
                          let name = EngineName.Match(metric.Name)
                          where name.Success
                          select new { Name = name, metric.Value }).ToArray();
            if (adapters.Length == 0)
                adapters = parsed.Select(entry => entry.Name.Groups["id"].Value)
                    .Distinct(StringComparer.OrdinalIgnoreCase)
                    .Select((id, index) => new GraphicsAdapter { Id = id, Name = "Graphics adapter " + (index + 1) }).ToArray();
            // Only correlate counters with physical adapters returned by DXCore.
            var names = processes.ToDictionary(process => process.Id, process => process.Name);
            return adapters.Select(adapter =>
            {
                var entries = parsed.Where(entry => entry.Name.Groups["id"].Value.Equals(adapter.Id, StringComparison.OrdinalIgnoreCase)).ToArray();
                var readings = entries.GroupBy(entry => new {
                    Physical = entry.Name.Groups["physical"].Value,
                    Engine = entry.Name.Groups["engine"].Value,
                    Type = entry.Name.Groups["type"].Value
                }).Select(group => new Metric {
                    Name = EngineLabel(group.Key.Type, group.Key.Engine),
                    Value = Math.Min(100, group.Sum(entry => entry.Value))
                }).OrderByDescending(metric => metric.Value).ToArray();
                return new GraphicsAdapter {
                    Id = adapter.Id,
                    Name = adapter.Name,
                    Integrated = adapter.Integrated,
                    Utilization = readings.Length > 0 ? (double?)readings[0].Value : null,
                    DedicatedBytes = AdapterMemory(dedicatedUsage, adapter.Id),
                    SharedBytes = AdapterMemory(sharedUsage, adapter.Id),
                    Engines = readings,
                    Processes = entries.Where(entry => entry.Value > 0).GroupBy(entry => entry.Name.Groups["pid"].Value)
                        .Select(group => new Metric {
                            Name = ProcessName(group.Key, names),
                            Value = Math.Min(100, group.Max(entry => entry.Value))
                        }).OrderByDescending(entry => entry.Value).ToArray()
                };
            }).ToArray();
        }

        private static double? AdapterMemory(Metric[] values, string id)
        {
            var matching = values.Where(metric => metric.Name.StartsWith(id + "_phys_", StringComparison.OrdinalIgnoreCase)).ToArray();
            return matching.Length == 0 ? (double?)null : matching.Sum(metric => metric.Value);
        }

        private static string EngineLabel(string type, string number)
        {
            if (String.IsNullOrEmpty(type)) return "Engine " + number;
            return Regex.Replace(type, "([a-z])([A-Z])", "$1 $2") + " / Engine " + number;
        }

        private static string ProcessName(string value, Dictionary<int, string> names)
        {
            int id;
            string name;
            return Int32.TryParse(value, out id) && names.TryGetValue(id, out name)
                ? name + " (" + value + ")" : "PID " + value;
        }

        private static Metric[] Values(IntPtr counter)
        {
            if (counter == IntPtr.Zero) return new Metric[0];
            uint size = 0, count;
            if (PdhGetFormattedCounterArrayW(counter, FormatDouble, ref size, out count, IntPtr.Zero) != MoreData ||
                size == 0 || size > 32 * 1024 * 1024) return new Metric[0];
            IntPtr items = Marshal.AllocHGlobal((int)size);
            try
            {
                if (PdhGetFormattedCounterArrayW(counter, FormatDouble, ref size, out count, items) != 0) return new Metric[0];
                int stride = Marshal.SizeOf(typeof(CounterItem));
                var metrics = new List<Metric>();
                for (int index = 0; index < count && (index + 1) * stride <= size; index++)
                {
                    var item = (CounterItem)Marshal.PtrToStructure(IntPtr.Add(items, index * stride), typeof(CounterItem));
                    double value = item.Formatted.Value;
                    if (item.Formatted.Status <= 1 && !Double.IsInfinity(value) && value >= 0)
                        metrics.Add(new Metric { Name = Marshal.PtrToStringUni(item.Name), Value = value });
                }
                return metrics.ToArray();
            }
            finally { Marshal.FreeHGlobal(items); }
        }

        private static T Method<T>(IntPtr instance, int slot) where T : class
        {
            IntPtr address = Marshal.ReadIntPtr(Marshal.ReadIntPtr(instance), slot * IntPtr.Size);
            return Marshal.GetDelegateForFunctionPointer(address, typeof(T)) as T;
        }

        internal static GraphicsAdapter[] Adapters()
        {
            var profiles = new List<GraphicsAdapter>();
            Guid factoryId = new Guid("78ee5945-c36e-4b13-a669-005dd11c0f06");
            Guid listId = new Guid("526c7776-40e9-459b-b711-f32ad76dfc28");
            Guid adapterId = new Guid("f0db4c7f-fe5a-42a2-bd62-f2a6cf6fc83e");
            Guid d3d11 = new Guid("8c47866b-7583-450d-f0f0-6bada895af4b");
            IntPtr factory = IntPtr.Zero, list = IntPtr.Zero;
            try
            {
                // Slots include the three IUnknown methods.
                if (DXCoreCreateAdapterFactory(ref factoryId, out factory) < 0 ||
                    Method<CreateList>(factory, 3)(factory, 1, ref d3d11, ref listId, out list) < 0)
                    return profiles.ToArray();
                uint count = Method<AdapterCount>(list, 4)(list);
                var get = Method<GetAdapter>(list, 3);
                for (uint index = 0; index < count; index++)
                {
                    IntPtr adapter;
                    if (get(list, index, ref adapterId, out adapter) < 0) continue;
                    try
                    {
                        bool? hardware = Flag(adapter, 11);
                        if (hardware == false) continue;
                        byte[] luid = Property(adapter, 0);
                        byte[] description = Property(adapter, 2);
                        if (luid.Length != 8 || description.Length == 0) continue;
                        string id = String.Format(CultureInfo.InvariantCulture, "luid_0x{0:X8}_0x{1:X8}",
                            BitConverter.ToUInt32(luid, 4), BitConverter.ToUInt32(luid, 0));
                        string name = System.Text.Encoding.UTF8.GetString(description).TrimEnd('\0');
                        profiles.Add(new GraphicsAdapter { Id = id, Name = name, Integrated = Flag(adapter, 12) });
                    }
                    finally { Marshal.Release(adapter); }
                }
            }
            catch (DllNotFoundException) { }
            catch (EntryPointNotFoundException) { }
            finally
            {
                if (list != IntPtr.Zero) Marshal.Release(list);
                if (factory != IntPtr.Zero) Marshal.Release(factory);
            }
            return profiles.ToArray();
        }

        private static bool? Flag(IntPtr adapter, uint property)
        {
            byte[] data = Property(adapter, property);
            return data.Length == 1 ? (bool?)(data[0] != 0) : null;
        }

        private static byte[] Property(IntPtr adapter, uint property)
        {
            UIntPtr size;
            if (Method<PropertySize>(adapter, 7)(adapter, property, out size) < 0 || size.ToUInt64() > 4096)
                return new byte[0];
            var result = new byte[size.ToUInt32()];
            IntPtr data = Marshal.AllocHGlobal(result.Length);
            try
            {
                if (Method<ReadProperty>(adapter, 6)(adapter, property, size, data) < 0) return new byte[0];
                Marshal.Copy(data, result, 0, result.Length);
                return result;
            }
            finally { Marshal.FreeHGlobal(data); }
        }
    }
}
