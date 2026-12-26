using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Linq;
using System.Runtime.InteropServices;
using System.Windows.Forms;

namespace Nori.Windows
{
    public static class WindowAppearance
    {
        [DllImport("shell32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
        private static extern int SetCurrentProcessExplicitAppUserModelID(string applicationId);

        [DllImport("user32.dll")]
        private static extern bool DestroyIcon(IntPtr icon);

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        private static extern IntPtr SendMessage(IntPtr window, uint message, IntPtr flags, IntPtr value);

        private static readonly IntPtr PerMonitorV2 = new IntPtr(-4);
        [DllImport("user32.dll", SetLastError = true)]
        private static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);
        [DllImport("user32.dll")]
        private static extern IntPtr GetWindowDpiAwarenessContext(IntPtr window);
        [DllImport("user32.dll")]
        private static extern bool AreDpiAwarenessContextsEqual(IntPtr first, IntPtr second);
        [DllImport("user32.dll")]
        private static extern uint GetDpiForWindow(IntPtr window);

        [DllImport("dwmapi.dll")]
        private static extern int DwmSetWindowAttribute(IntPtr window, int attribute, ref int value, int size);

        public static void IdentifyForTaskbar()
        {
            Marshal.ThrowExceptionForHR(SetCurrentProcessExplicitAppUserModelID("mk-tdev.Nori"));
        }

        public static void EnableNativeDpi()
        {
            // Windows PowerShell owns the process manifest. Make its dashboard UI thread per-monitor aware.
            if (SetThreadDpiAwarenessContext(PerMonitorV2) == IntPtr.Zero)
                throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
        }

        public static bool IsPerMonitorV2(IntPtr window)
        {
            return AreDpiAwarenessContextsEqual(GetWindowDpiAwarenessContext(window), PerMonitorV2);
        }

        public static int WindowDpi(IntPtr window)
        {
            uint dpi = GetDpiForWindow(window);
            return dpi == 0 ? 96 : (int)dpi;
        }

        public static Icon LoadIcon(string installedIcon, string brandImage)
        {
            if (System.IO.File.Exists(installedIcon)) return new Icon(installedIcon);
            using (var source = new Bitmap(brandImage))
            using (var scaled = new Bitmap(source, 64, 64))
            {
                IntPtr handle = scaled.GetHicon();
                try
                {
                    using (var icon = Icon.FromHandle(handle)) return (Icon)icon.Clone();
                }
                finally { DestroyIcon(handle); }
            }
        }

        public static bool HasWindowIcons(IntPtr window)
        {
            const uint getIcon = 0x007f;
            return SendMessage(window, getIcon, IntPtr.Zero, IntPtr.Zero) != IntPtr.Zero &&
                SendMessage(window, getIcon, new IntPtr(1), IntPtr.Zero) != IntPtr.Zero;
        }

        public static void DarkCaption(IntPtr window)
        {
            int enabled = 1;
            int caption = ColorTranslator.ToWin32(Style.Background);
            int foreground = ColorTranslator.ToWin32(Style.Text);
            DwmSetWindowAttribute(window, 20, ref enabled, sizeof(int));
            DwmSetWindowAttribute(window, 35, ref caption, sizeof(int));
            DwmSetWindowAttribute(window, 36, ref foreground, sizeof(int));
        }
    }

    internal static class Style
    {
        internal static readonly Color Background = Color.FromArgb(11, 23, 38);
        internal static readonly Color Surface = Color.FromArgb(19, 34, 52);
        internal static readonly Color Border = Color.FromArgb(42, 63, 83);
        internal static readonly Color Text = Color.FromArgb(237, 245, 255);
        internal static readonly Color Muted = Color.FromArgb(163, 184, 205);
        internal static readonly Color Aqua = Color.FromArgb(104, 225, 210);

        internal static int Scale(Control control, int value)
        {
            int dpi = control.IsHandleCreated ? WindowAppearance.WindowDpi(control.Handle) : 96;
            return (value * dpi + 48) / 96;
        }

        internal static GraphicsPath Round(Rectangle rect, int radius)
        {
            var path = new GraphicsPath();
            int diameter = Math.Min(radius * 2, Math.Min(rect.Width, rect.Height));
            if (diameter < 2)
            {
                path.AddRectangle(rect);
                return path;
            }
            path.AddArc(rect.X, rect.Y, diameter, diameter, 180, 90);
            path.AddArc(rect.Right - diameter, rect.Y, diameter, diameter, 270, 90);
            path.AddArc(rect.Right - diameter, rect.Bottom - diameter, diameter, diameter, 0, 90);
            path.AddArc(rect.X, rect.Bottom - diameter, diameter, diameter, 90, 90);
            path.CloseFigure();
            return path;
        }

        internal static void Label(Graphics graphics, string text, Font font, Rectangle box, Color color,
            TextFormatFlags alignment = TextFormatFlags.Left)
        {
            TextRenderer.DrawText(graphics, text, font, box, color,
                alignment | TextFormatFlags.VerticalCenter | TextFormatFlags.NoPrefix |
                TextFormatFlags.EndEllipsis | TextFormatFlags.SingleLine);
        }
    }

    public sealed class SurfacePanel : Panel
    {
        public SurfacePanel() { SetStyle(ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw, true); }

        protected override void OnPaintBackground(PaintEventArgs e)
        {
            e.Graphics.Clear(Parent == null ? Style.Background : Parent.BackColor);
            if (Width < 2 || Height < 2) return;
            e.Graphics.SmoothingMode = SmoothingMode.AntiAlias;
            using (var shape = Style.Round(new Rectangle(0, 0, Width - 1, Height - 1), Style.Scale(this, 13)))
            using (var brush = new LinearGradientBrush(ClientRectangle, BackColor, Color.FromArgb(16, 29, 46), 55))
            using (var line = new Pen(Style.Border))
            {
                e.Graphics.FillPath(brush, shape);
                e.Graphics.DrawPath(line, shape);
            }
        }
    }

    public sealed class DashboardButton : Button
    {
        private bool hover;

        public DashboardButton() { SetStyle(ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw, true); }

        protected override void OnMouseEnter(EventArgs e)
        {
            base.OnMouseEnter(e);
            hover = true;
            Invalidate();
        }

        protected override void OnMouseLeave(EventArgs e)
        {
            base.OnMouseLeave(e);
            hover = false;
            Invalidate();
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            if (Width < 2 || Height < 2) return;
            var graphics = e.Graphics;
            if (Parent != null && Parent.BackColor.A < 255)
            {
                var state = graphics.Save();
                try
                {
                    graphics.TranslateTransform(-Left, -Top);
                    InvokePaintBackground(Parent, new PaintEventArgs(graphics, Bounds));
                }
                finally { graphics.Restore(state); }
            }
            else
                graphics.Clear(Parent == null ? Style.Background : Parent.BackColor);
            graphics.SmoothingMode = SmoothingMode.AntiAlias;
            Color fill = hover && Enabled ? ControlPaint.Light(BackColor, 0.11f) : BackColor;
            using (var shape = Style.Round(new Rectangle(0, 0, Width - 1, Height - 1), Style.Scale(this, 8)))
            using (var brush = new SolidBrush(fill))
                graphics.FillPath(brush, shape);
            var align = TextAlign == ContentAlignment.MiddleLeft ? TextFormatFlags.Left : TextFormatFlags.HorizontalCenter;
            var box = new Rectangle(Padding.Left, 0, Math.Max(0, Width - Padding.Horizontal), Height);
            Style.Label(graphics, Text, Font, box, Enabled ? ForeColor : Color.FromArgb(126, 151, 173), align);
            if (Focused && ShowFocusCues) ControlPaint.DrawFocusRectangle(graphics, Rectangle.Inflate(ClientRectangle, -3, -3));
        }
    }

    public sealed class DashboardTable : ListView
    {
        private int[] preferred;

        public DashboardTable()
        {
            DoubleBuffered = true;
            OwnerDraw = true;
        }

        public void SetColumnWeights(int[] widths)
        {
            preferred = widths;
            ResizeColumns();
        }

        protected override void OnSizeChanged(EventArgs e)
        {
            base.OnSizeChanged(e);
            ResizeColumns();
        }

        private void ResizeColumns()
        {
            if (preferred == null || Columns.Count != preferred.Length) return;
            int space = Math.Max(1, ClientSize.Width);
            int total = preferred.Sum();
            int allocated = 0;
            for (int i = 0; i < preferred.Length; i++)
            {
                int width = i == preferred.Length - 1 ? space - allocated : space * preferred[i] / total;
                Columns[i].Width = Math.Max(Style.Scale(this, 60), width);
                allocated += Columns[i].Width;
            }
        }

        protected override void OnDrawColumnHeader(DrawListViewColumnHeaderEventArgs e)
        {
            using (var color = new SolidBrush(Color.FromArgb(28, 48, 68)))
                e.Graphics.FillRectangle(color, e.Bounds);
            var box = GetTextBounds(e.Bounds);
            Style.Label(e.Graphics, e.Header.Text, Font, box, Style.Muted);
        }

        protected override void OnDrawSubItem(DrawListViewSubItemEventArgs e)
        {
            Color shade = e.Item.Selected ? Color.FromArgb(32, 63, 85) :
                e.ItemIndex % 2 == 0 ? Style.Surface : Color.FromArgb(22, 39, 57);
            using (var color = new SolidBrush(shade)) e.Graphics.FillRectangle(color, e.Bounds);
            var box = GetTextBounds(e.Bounds);
            Style.Label(e.Graphics, e.SubItem.Text, Font, box, e.ColumnIndex == 0 ? Style.Text : Style.Muted);
        }

        private Rectangle GetTextBounds(Rectangle bounds)
        {
            return new Rectangle(bounds.X + Style.Scale(this, 10), bounds.Y,
                Math.Max(0, bounds.Width - Style.Scale(this, 14)), bounds.Height);
        }
    }

    public sealed class HistoryView : Control
    {
        private string[] labels = new string[0];
        private Color[] colors = new Color[0];
        private bool[] legendVisible;
        private readonly List<double[]> readings = new List<double[]>();
        private double? floor, ceiling;
        private int visiblePoints = 60;
        private string unit = "";

        public HistoryView()
        {
            SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint |
                ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw, true);
            ForeColor = Style.Text;
            BackColor = Style.Background;
            AccessibleRole = AccessibleRole.Chart;
        }

        public int SampleCount { get { return readings.Count; } }
        public int VisiblePoints
        {
            get { return visiblePoints; }
            set { visiblePoints = Math.Min(450, Math.Max(30, value)); Invalidate(); }
        }

        public void Configure(string[] names, Color[] palette, string suffix, double? minimum, double? maximum)
        {
            labels = names;
            colors = palette;
            unit = suffix;
            floor = minimum;
            ceiling = maximum;
            AccessibleName = String.Join(", ", names) + " history";
        }

        public void Push(double[] values)
        {
            if (values.Length != labels.Length) throw new ArgumentException("One value per chart series is required.");
            if (readings.Count == 450) readings.RemoveAt(0);
            readings.Add(values);
            Invalidate();
        }

        public void SetLegendVisibility(bool[] visible)
        {
            legendVisible = visible;
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            base.OnPaint(e);
            if (Width < Px(115) || Height < Px(82)) return;
            var g = e.Graphics;
            g.SmoothingMode = SmoothingMode.AntiAlias;
            using (var outline = Style.Round(new Rectangle(0, 0, Width - 1, Height - 1), Px(13)))
            using (var brush = new LinearGradientBrush(ClientRectangle, Style.Surface, Color.FromArgb(15, 30, 47), 90))
            using (var line = new Pen(Style.Border))
            {
                g.FillPath(brush, outline);
                g.DrawPath(line, outline);
            }

            using (var tickFont = new Font("Segoe UI", 9f))
            using (var grid = new Pen(Color.FromArgb(41, 62, 82)))
            {
                var plot = new Rectangle(Px(52), Px(43), Width - Px(70), Height - Px(68));
                var visible = readings.Skip(Math.Max(0, readings.Count - VisiblePoints)).ToArray();
                var measured = visible.SelectMany(row => row).Where(value => !double.IsNaN(value)).ToArray();
                double minimum = floor ?? 0;
                double high = measured.Length == 0 ? minimum + 1 : measured.Max();
                double maximum = ceiling ?? Math.Max(minimum + 1, RoundScale(high));
                DrawLegend(g, tickFont);

                int steps = unit == "°" ? 5 : 4;
                for (int tick = 0; tick <= steps; tick++)
                {
                    int y = plot.Top + plot.Height * tick / steps;
                    g.DrawLine(grid, plot.Left, y, plot.Right, y);
                    string number = (maximum - (maximum - minimum) * tick / steps).ToString("0.#") + unit;
                    Style.Label(g, number, tickFont, new Rectangle(Px(4), y - Px(9), Px(42), Px(18)), Style.Muted, TextFormatFlags.Right);
                }
                for (int tick = 0; tick <= 4; tick++)
                {
                    int x = plot.Left + plot.Width * tick / 4;
                    g.DrawLine(grid, x, plot.Top, x, plot.Bottom);
                }
                Style.Label(g, "-" + (VisiblePoints * 2 / 60) + " min", tickFont,
                    new Rectangle(plot.Left, plot.Bottom + Px(4), Px(72), Px(16)), Style.Muted);
                Style.Label(g, "Now", tickFont, new Rectangle(plot.Right - Px(40), plot.Bottom + Px(4), Px(40), Px(16)),
                    Style.Muted, TextFormatFlags.Right);
                if (measured.Length == 0)
                {
                    Style.Label(g, "Waiting for readings", Font, plot, Style.Muted, TextFormatFlags.HorizontalCenter);
                    return;
                }

                var state = g.Save();
                g.SetClip(plot);
                for (int series = 0; series < labels.Length; series++)
                {
                    var segment = new List<PointF>();
                    for (int i = 0; i < visible.Length; i++)
                    {
                        double value = visible[i][series];
                        if (double.IsNaN(value))
                        {
                            DrawSegment(g, plot, segment, colors[series], series == 0);
                            segment.Clear();
                            continue;
                        }
                        float x = plot.Right - (visible.Length - i - 1) * plot.Width / (float)(VisiblePoints - 1);
                        float y = plot.Bottom - (float)((value - minimum) / (maximum - minimum) * plot.Height);
                        segment.Add(new PointF(x, y));
                    }
                    DrawSegment(g, plot, segment, colors[series], series == 0);
                }
                g.Restore(state);
            }
        }

        private void DrawLegend(Graphics graphics, Font font)
        {
            int x = Px(17);
            for (int i = 0; i < labels.Length; i++)
            {
                if (legendVisible != null && !legendVisible[i]) continue;
                int width = TextRenderer.MeasureText(graphics, labels[i], font, Size.Empty, TextFormatFlags.NoPadding).Width;
                if (x + width + Px(20) > Width) break;
                using (var brush = new SolidBrush(colors[i])) graphics.FillEllipse(brush, x, Px(16), Px(7), Px(7));
                Style.Label(graphics, labels[i], font, new Rectangle(x + Px(12), Px(8), width + Px(12), Px(23)), Style.Text);
                x += width + Px(28);
            }
        }

        private int Px(int value) { return Style.Scale(this, value); }

        private static void DrawSegment(Graphics graphics, Rectangle plot, List<PointF> points, Color color, bool fill)
        {
            if (points.Count == 0) return;
            if (points.Count == 1)
            {
                using (var dot = new SolidBrush(color))
                    graphics.FillEllipse(dot, points[0].X - 2, points[0].Y - 2, 4, 4);
                return;
            }
            if (fill)
            {
                var area = new List<PointF>(points);
                area.Add(new PointF(points[points.Count - 1].X, plot.Bottom));
                area.Add(new PointF(points[0].X, plot.Bottom));
                using (var gradient = new LinearGradientBrush(plot, Color.FromArgb(75, color), Color.FromArgb(5, color), 90))
                    graphics.FillPolygon(gradient, area.ToArray());
            }
            using (var pen = new Pen(color, 2.1f)) graphics.DrawLines(pen, points.ToArray());
        }

        private static double RoundScale(double value)
        {
            if (value <= 0) return 1;
            double magnitude = Math.Pow(10, Math.Floor(Math.Log10(value)));
            return Math.Ceiling(value / magnitude) * magnitude;
        }
    }

    public sealed class CoreGrid : ScrollableControl
    {
        private string[] names = new string[0];
        private double[] values = new double[0];
        private int CellHeight { get { return Px(46); } }
        private int Gap { get { return Px(8); } }

        public CoreGrid()
        {
            SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint |
                ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw, true);
            AutoScroll = true;
            TabStop = true;
            AccessibleName = "Logical processor utilization";
            BackColor = Style.Background;
        }

        private int Px(int value) { return Style.Scale(this, value); }
        private int Columns { get { return Math.Max(1, Math.Min(6, Math.Max(0, ClientSize.Width - Px(18)) / Px(142))); } }
        public int CoreCount { get { return names.Length; } }

        public void SetCores(string[] coreNames, double[] utilization)
        {
            if (coreNames.Length != utilization.Length) throw new ArgumentException("Core readings are incomplete.");
            names = coreNames;
            values = utilization;
            UpdateScroll();
            AccessibleDescription = String.Join(", ", names.Select((name, index) =>
                name + " " + values[index].ToString("0") + "%"));
            Invalidate();
        }

        protected override void OnResize(EventArgs e)
        {
            base.OnResize(e);
            UpdateScroll();
        }

        protected override void OnScroll(ScrollEventArgs e)
        {
            base.OnScroll(e);
            Invalidate();
        }

        private void UpdateScroll()
        {
            int rows = (names.Length + Columns - 1) / Columns;
            AutoScrollMinSize = new Size(0, rows * (CellHeight + Gap));
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            base.OnPaint(e);
            var g = e.Graphics;
            g.SmoothingMode = SmoothingMode.AntiAlias;
            if (names.Length == 0)
            {
                Style.Label(g, "Logical processor counters unavailable", Font, ClientRectangle, Style.Muted,
                    TextFormatFlags.HorizontalCenter);
                return;
            }
            int columns = Columns;
            int width = Math.Max(1, (ClientSize.Width - (columns - 1) * Gap) / columns);
            using (var fill = new SolidBrush(Style.Surface))
            using (var progress = new SolidBrush(Style.Aqua))
            using (var track = new SolidBrush(Style.Border))
            using (var border = new Pen(Style.Border))
            {
                for (int i = 0; i < names.Length; i++)
                {
                    int x = i % columns * (width + Gap);
                    int y = i / columns * (CellHeight + Gap) + AutoScrollPosition.Y;
                    if (y + CellHeight < 0 || y > Height) continue;
                    var tile = new Rectangle(x, y, width - 2, CellHeight);
                    using (var shape = Style.Round(tile, Px(8)))
                    {
                        g.FillPath(fill, shape);
                        g.DrawPath(border, shape);
                    }
                    Style.Label(g, "CPU " + names[i], Font, new Rectangle(x + Px(10), y + Px(3), width - Px(52), Px(23)), Style.Muted);
                    Style.Label(g, values[i].ToString("0") + "%", Font, new Rectangle(x + width - Px(50), y + Px(3), Px(39), Px(23)),
                        Style.Text, TextFormatFlags.Right);
                    int length = Math.Max(1, width - Px(22));
                    g.FillRectangle(track, x + Px(10), y + Px(32), length, Px(4));
                    int used = (int)(length * Math.Min(100, Math.Max(0, values[i])) / 100);
                    if (used > 0) g.FillRectangle(progress, x + Px(10), y + Px(32), used, Px(4));
                }
            }
        }
    }
}
