using System.Drawing.Drawing2D;

namespace EnspDoctor;

/// <summary>GDI+ 自绘控件：圆角卡片/按钮/胶囊分段/徽章/列表行（参考图 v1）。</summary>
internal static class Gfx
{
    public static GraphicsPath RoundedRect(RectangleF r, float radius)
    {
        var path = new GraphicsPath();
        var d = radius * 2;
        path.AddArc(r.X, r.Y, d, d, 180, 90);
        path.AddArc(r.Right - d, r.Y, d, d, 270, 90);
        path.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90);
        path.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
        path.CloseFigure();
        return path;
    }

    public static void Smooth(Graphics g)
    {
        g.SmoothingMode = SmoothingMode.AntiAlias;
        g.TextRenderingHint = System.Drawing.Text.TextRenderingHint.ClearTypeGridFit;
    }
}

internal sealed class RoundedPanel : Panel
{
    public float Radius { get; set; } = 16;
    public Color FillColor { get; set; } = Color.White;
    public Color BorderColor { get; set; } = Color.FromArgb(226, 235, 240);

    public RoundedPanel()
    {
        SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer |
                 ControlStyles.ResizeRedraw | ControlStyles.UserPaint, true);
        BackColor = Color.FromArgb(238, 243, 246);
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        var g = e.Graphics;
        Gfx.Smooth(g);
        var rect = new RectangleF(1, 1, Width - 3, Height - 5);
        using (var shadow = Gfx.RoundedRect(new RectangleF(rect.X, rect.Y + 3, rect.Width, rect.Height), Radius))
        using (var brush = new SolidBrush(Color.FromArgb(22, 28, 43, 51)))
            g.FillPath(brush, shadow);
        using (var path = Gfx.RoundedRect(rect, Radius))
        {
            using var fill = new SolidBrush(FillColor);
            g.FillPath(fill, path);
            using var pen = new Pen(BorderColor);
            g.DrawPath(pen, path);
        }
        base.OnPaint(e);
    }
}

internal sealed class RoundedButton : Button
{
    public enum Kind { Primary, Secondary, Text }

    public Kind ButtonKind { get; set; } = Kind.Secondary;
    private bool _hover;

    public RoundedButton()
    {
        FlatStyle = FlatStyle.Flat;
        FlatAppearance.BorderSize = 0;
        Font = new Font("Microsoft YaHei UI", 11f, FontStyle.Bold);
        Cursor = Cursors.Hand;
        SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer |
                 ControlStyles.ResizeRedraw | ControlStyles.UserPaint, true);
        BackColor = Color.FromArgb(238, 243, 246);
    }

    protected override void OnMouseEnter(EventArgs e) { _hover = true; Invalidate(); base.OnMouseEnter(e); }
    protected override void OnMouseLeave(EventArgs e) { _hover = false; Invalidate(); base.OnMouseLeave(e); }
    protected override void OnEnabledChanged(EventArgs e) { Invalidate(); base.OnEnabledChanged(e); }

    protected override void OnPaint(PaintEventArgs e)
    {
        var g = e.Graphics;
        Gfx.Smooth(g);
        using (var bgBrush = new SolidBrush(Parent?.BackColor ?? BackColor))
            g.FillRectangle(bgBrush, ClientRectangle);
        var rect = new RectangleF(1, 1, Width - 3, Height - 3);
        Color fill, fore, border;
        switch (ButtonKind)
        {
            case Kind.Primary:
                fill = !Enabled ? Color.FromArgb(160, 190, 210)
                    : _hover ? Color.FromArgb(10, 110, 170) : Color.FromArgb(18, 131, 196);
                fore = Color.White; border = fill;
                break;
            case Kind.Secondary:
                fill = _hover && Enabled ? Color.FromArgb(240, 247, 251) : Color.White;
                fore = Enabled ? Color.FromArgb(11, 110, 153) : Color.FromArgb(150, 165, 173);
                border = Color.FromArgb(201, 217, 226);
                break;
            default:
                fill = Parent?.BackColor ?? Color.FromArgb(238, 243, 246);
                fore = Enabled ? Color.FromArgb(67, 85, 95) : Color.FromArgb(160, 175, 183);
                border = fill;
                break;
        }
        if (ButtonKind != Kind.Text)
        {
            using var path = Gfx.RoundedRect(rect, 12);
            using var brush = new SolidBrush(fill);
            g.FillPath(brush, path);
            using var pen = new Pen(border);
            g.DrawPath(pen, path);
        }
        TextRenderer.DrawText(g, Text, Font, ClientRectangle, fore,
            TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter);
    }
}

/// <summary>路线胶囊分段切换（自动判定/原版路线/垫片路线）。</summary>
internal sealed class SegmentedControl : Control
{
    public string[] Items { get; set; } = Array.Empty<string>();
    public int SelectedIndex { get; set; }
    public event EventHandler? SelectedIndexChanged;

    public SegmentedControl()
    {
        SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer |
                 ControlStyles.ResizeRedraw | ControlStyles.UserPaint, true);
        BackColor = Color.FromArgb(238, 243, 246);
        Cursor = Cursors.Hand;
        Font = new Font("Microsoft YaHei UI", 10.5f);
    }

    protected override void OnMouseClick(MouseEventArgs e)
    {
        base.OnMouseClick(e);
        if (!Enabled || Items.Length == 0) return;
        var idx = Math.Min(Items.Length - 1, e.X * Items.Length / Math.Max(1, Width));
        if (idx != SelectedIndex)
        {
            SelectedIndex = idx;
            Invalidate();
            SelectedIndexChanged?.Invoke(this, EventArgs.Empty);
        }
    }

    protected override void OnEnabledChanged(EventArgs e) { Invalidate(); base.OnEnabledChanged(e); }

    protected override void OnPaint(PaintEventArgs e)
    {
        var g = e.Graphics;
        Gfx.Smooth(g);
        var track = new RectangleF(0, 0, Width - 1, Height - 1);
        using (var path = Gfx.RoundedRect(track, Height / 2f))
        using (var brush = new SolidBrush(Color.FromArgb(225, 234, 239)))
            g.FillPath(brush, path);
        if (Items.Length == 0) return;
        var segW = (float)Width / Items.Length;
        for (var i = 0; i < Items.Length; i++)
        {
            var seg = new RectangleF(i * segW + 4, 4, segW - 8, Height - 8);
            var selected = i == SelectedIndex;
            if (selected)
            {
                using var shadow = Gfx.RoundedRect(new RectangleF(seg.X, seg.Y + 2, seg.Width, seg.Height), seg.Height / 2);
                using var sb = new SolidBrush(Color.FromArgb(28, 28, 43, 51));
                g.FillPath(sb, shadow);
                using var path = Gfx.RoundedRect(seg, seg.Height / 2);
                using var brush = new SolidBrush(Color.White);
                g.FillPath(brush, path);
            }
            var font = new Font(Font.FontFamily, Font.Size, selected ? FontStyle.Bold : FontStyle.Regular);
            var fore = !Enabled ? Color.FromArgb(150, 165, 173)
                : selected ? Color.FromArgb(11, 110, 153) : Color.FromArgb(90, 109, 119);
            TextRenderer.DrawText(g, Items[i], font, Rectangle.Round(seg), fore,
                TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter);
            font.Dispose();
        }
    }
}

/// <summary>顶部蓝绿渐变图标（圆角方块 + 对勾）。</summary>
internal sealed class LogoControl : Control
{
    public LogoControl()
    {
        SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer |
                 ControlStyles.ResizeRedraw | ControlStyles.UserPaint, true);
        BackColor = Color.FromArgb(238, 243, 246);
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        var g = e.Graphics;
        Gfx.Smooth(g);
        var rect = new RectangleF(0, 0, Width - 1, Height - 1);
        using (var path = Gfx.RoundedRect(rect, 16))
        using (var brush = new LinearGradientBrush(rect,
                   Color.FromArgb(11, 138, 122), Color.FromArgb(18, 131, 196), 45f))
            g.FillPath(brush, path);
        using var pen = new Pen(Color.White, 5f) { StartCap = LineCap.Round, EndCap = LineCap.Round };
        g.DrawEllipse(new Pen(Color.FromArgb(220, 255, 255, 255), 3.5f),
            Width * 0.24f, Height * 0.24f, Width * 0.52f, Height * 0.52f);
        g.DrawLines(pen, new[]
        {
            new PointF(Width * 0.36f, Height * 0.52f),
            new PointF(Width * 0.47f, Height * 0.63f),
            new PointF(Width * 0.65f, Height * 0.40f),
        });
    }
}

/// <summary>英雄卡圆形徽章（光晕 + 圆 + 符号），颜色随档位变。</summary>
internal sealed class BadgeControl : Control
{
    private string _symbol = "?";
    private Color _color = Color.FromArgb(130, 152, 163);

    public BadgeControl()
    {
        SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer |
                 ControlStyles.ResizeRedraw | ControlStyles.UserPaint, true);
        BackColor = Color.White;
    }

    public void SetState(string symbol, Color color)
    {
        _symbol = symbol;
        _color = color;
        Invalidate();
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        var g = e.Graphics;
        Gfx.Smooth(g);
        var d = Math.Min(Width, Height);
        using (var halo = new SolidBrush(Color.FromArgb(38, _color)))
            g.FillEllipse(halo, 2, 2, d - 4, d - 4);
        var inset = d * 0.11f;
        using (var brush = new SolidBrush(_color))
            g.FillEllipse(brush, inset, inset, d - inset * 2, d - inset * 2);
        if (_symbol == "✓")
        {
            using var pen = new Pen(Color.White, 5.5f) { StartCap = LineCap.Round, EndCap = LineCap.Round };
            g.DrawLines(pen, new[]
            {
                new PointF(d * 0.34f, d * 0.52f),
                new PointF(d * 0.46f, d * 0.64f),
                new PointF(d * 0.67f, d * 0.38f),
            });
        }
        else
        {
            using var font = new Font("Microsoft YaHei UI", d * 0.34f, FontStyle.Bold);
            TextRenderer.DrawText(g, _symbol, font, new Rectangle(0, 0, d, d), Color.White,
                TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter);
        }
    }
}

/// <summary>页签文字（选中蓝字 + 下划线）。</summary>
internal sealed class TabLabel : Control
{
    private bool _selected;
    public bool Selected
    {
        get => _selected;
        set { _selected = value; Invalidate(); }
    }

    public TabLabel()
    {
        SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer |
                 ControlStyles.ResizeRedraw | ControlStyles.UserPaint, true);
        BackColor = Color.FromArgb(238, 243, 246);
        Cursor = Cursors.Hand;
        Height = 40;
        Margin = new Padding(0, 0, 34, 0);
        Font = new Font("Microsoft YaHei UI", 12f);
    }

    protected override void OnTextChanged(EventArgs e)
    {
        base.OnTextChanged(e);
        Width = TextRenderer.MeasureText(Text, Font).Width + 8;
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        var g = e.Graphics;
        Gfx.Smooth(g);
        var font = new Font(Font.FontFamily, Font.Size, _selected ? FontStyle.Bold : FontStyle.Regular);
        var fore = _selected ? Color.FromArgb(11, 110, 153) : Color.FromArgb(100, 122, 134);
        TextRenderer.DrawText(g, Text, font, new Rectangle(0, 0, Width, Height - 8), fore,
            TextFormatFlags.Left | TextFormatFlags.VerticalCenter);
        font.Dispose();
        if (_selected)
        {
            using var brush = new SolidBrush(Color.FromArgb(18, 131, 196));
            g.FillRectangle(brush, 0, Height - 4, Width, 3);
        }
    }
}

/// <summary>自查列表卡片式行：状态图标 + 项目 + 证据（单行省略）+ 右侧分级标签。</summary>
internal sealed class CheckRow : Control
{
    public string Title { get; set; } = "";
    public string Evidence { get; set; } = "";
    public string TagText { get; set; } = "";
    public string Symbol { get; set; } = "✓";
    public Color Accent { get; set; } = Color.FromArgb(23, 164, 92);

    public CheckRow()
    {
        SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer |
                 ControlStyles.ResizeRedraw | ControlStyles.UserPaint, true);
        BackColor = Color.White;
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        var g = e.Graphics;
        Gfx.Smooth(g);
        // 状态图标
        using (var halo = new SolidBrush(Color.FromArgb(34, Accent)))
            g.FillEllipse(halo, 16, Height / 2f - 15, 30, 30);
        using (var font = new Font("Microsoft YaHei UI", 11f, FontStyle.Bold))
            TextRenderer.DrawText(g, Symbol, font, new Rectangle(16, Height / 2 - 15, 30, 30), Accent,
                TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter);
        // 项目名
        using (var font = new Font("Microsoft YaHei UI", 11f, FontStyle.Bold))
            TextRenderer.DrawText(g, Title, font, new Rectangle(62, 0, 300, Height),
                Color.FromArgb(28, 43, 51),
                TextFormatFlags.Left | TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis);
        // 右侧标签
        using var tagFont = new Font("Microsoft YaHei UI", 9.5f, FontStyle.Bold);
        var tagW = TextRenderer.MeasureText(TagText, tagFont).Width + 28;
        var tagRect = new RectangleF(Width - tagW - 18, Height / 2f - 15, tagW, 30);
        using (var path = Gfx.RoundedRect(tagRect, 15))
        using (var brush = new SolidBrush(Color.FromArgb(34, Accent)))
            g.FillPath(brush, path);
        TextRenderer.DrawText(g, TagText, tagFont, Rectangle.Round(tagRect), Accent,
            TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter);
        // 证据
        var evidenceRect = new Rectangle(372, 0, Math.Max(80, Width - 372 - tagW - 36), Height);
        using (var font = new Font("Microsoft YaHei UI", 10.5f))
            TextRenderer.DrawText(g, Evidence, font, evidenceRect, Color.FromArgb(100, 122, 134),
                TextFormatFlags.Left | TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis);
        // 分隔线
        using var pen = new Pen(Color.FromArgb(237, 242, 245));
        g.DrawLine(pen, 16, Height - 1, Width - 16, Height - 1);
    }
}
