using System;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text;
using Microsoft.VisualBasic.FileIO;

namespace Nori.Windows
{
    public sealed class CpuTemperature
    {
        public string Name { get; set; }
        public double Celsius { get; set; }
    }

    public sealed class TemperatureProvider
    {
        private readonly string folder;

        public TemperatureProvider(string logFolder) { folder = logFolder; }

        public CpuTemperature Read()
        {
            if (String.IsNullOrEmpty(folder) || !Directory.Exists(folder)) return null;
            try
            {
                DateTime now = DateTime.Now;
                string log = Directory.EnumerateFiles(folder, "LibreHardwareMonitorLog-" + now.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture) + "*.csv")
                    .OrderByDescending(File.GetLastWriteTimeUtc).FirstOrDefault();
                if (log == null) return null;

                string idRow, labelRow;
                using (var reader = new StreamReader(new FileStream(log, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete)))
                {
                    idRow = reader.ReadLine();
                    labelRow = reader.ReadLine();
                }
                if (String.IsNullOrEmpty(idRow) || String.IsNullOrEmpty(labelRow)) return null;

                using (var file = new FileStream(log, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
                {
                    byte[] buffer = new byte[(int)Math.Min(file.Length, 32768)];
                    file.Seek(-buffer.Length, SeekOrigin.End);
                    int read = 0;
                    while (read < buffer.Length)
                    {
                        int count = file.Read(buffer, read, buffer.Length - read);
                        if (count == 0) break;
                        read += count;
                    }
                    string tail = Encoding.UTF8.GetString(buffer, 0, read);
                    int lastBreak = tail.LastIndexOf('\n');
                    if (lastBreak < 0) return null;
                    string[] rows = tail.Substring(0, lastBreak).Split('\n');
                    return ReadRow(idRow, labelRow, rows[rows.Length - 1], now);
                }
            }
            catch (IOException) { return null; }
            catch (UnauthorizedAccessException) { return null; }
        }

        public static CpuTemperature ReadRow(string idRow, string labelRow, string dataRow, DateTime now)
        {
            string[] ids, labels, fields;
            try
            {
                ids = idRow.Split(',');
                using (var labelsReader = new TextFieldParser(new StringReader(labelRow)))
                {
                    labelsReader.SetDelimiters(",");
                    labels = labelsReader.ReadFields();
                }
                fields = dataRow.TrimEnd('\r').Split(',');
            }
            catch (MalformedLineException) { return null; }
            DateTime at;
            if (labels == null || fields.Length != ids.Length || labels.Length != ids.Length ||
                !DateTime.TryParseExact(fields[0], "G", CultureInfo.InvariantCulture, DateTimeStyles.None, out at) ||
                Math.Abs((now - at).TotalSeconds) > 12) return null;

            CpuTemperature result = null;
            int priority = 0;
            for (int index = 1; index < fields.Length; index++)
            {
                string id = ids[index];
                if (!(id.StartsWith("/intelcpu/", StringComparison.OrdinalIgnoreCase) ||
                      id.StartsWith("/amdcpu/", StringComparison.OrdinalIgnoreCase) ||
                      id.StartsWith("/cpu/", StringComparison.OrdinalIgnoreCase)) ||
                    id.IndexOf("/temperature/", StringComparison.OrdinalIgnoreCase) < 0) continue;
                string name = labels[index];
                int rank = Priority(name);
                double degrees;
                if (rank < 1 || rank < priority ||
                    !Double.TryParse(fields[index], NumberStyles.Float, CultureInfo.InvariantCulture, out degrees) ||
                    !(degrees > 0 && degrees <= 125)) continue;
                if (result == null || rank > priority || degrees > result.Celsius)
                {
                    result = new CpuTemperature { Name = name, Celsius = degrees };
                    priority = rank;
                }
            }
            return result;
        }

        private static int Priority(string name)
        {
            if (name.IndexOf("distance", StringComparison.OrdinalIgnoreCase) >= 0) return 0;
            if (name.IndexOf("package", StringComparison.OrdinalIgnoreCase) >= 0 ||
                name.IndexOf("Tctl", StringComparison.OrdinalIgnoreCase) >= 0) return 3;
            if (name.IndexOf("Core Max", StringComparison.OrdinalIgnoreCase) >= 0) return 2;
            if (name.IndexOf("Core #", StringComparison.OrdinalIgnoreCase) >= 0 ||
                name.IndexOf("CCD", StringComparison.OrdinalIgnoreCase) >= 0) return 1;
            return 0;
        }
    }
}
