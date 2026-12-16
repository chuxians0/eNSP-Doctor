using System.Diagnostics;
using System.Drawing.Drawing2D;
using System.Security.Principal;

namespace EnspDoctor;

/// <summary>
/// 主窗口：按已确认参考图 v1 实现（浅色背景 + 白色圆角卡片 + 蓝绿主色）。
/// 判定/修复逻辑不重写，仍走内嵌 PowerShell 脚本的 -GuiMode 行协议；
/// 「一键修复」为无人值守：只弹一次总确认，之后脚本以 -Unattended 全程自动执行。
/// </summary>
internal sealed class MainForm : Form
{
    private static readonly Color Bg = Color.FromArgb(238, 243, 246);
    private static readonly Color Ink = Color.FromArgb(28, 43, 51);
    private static readonly Color Muted = Color.FromArgb(100, 122, 134);
    private static readonly Color Blue = Color.FromArgb(18, 131, 196);
    private static readonly Color Green = Color.FromArgb(23, 164, 92);
    private static readonly Color GreenDark = Color.FromArgb(15, 122, 67);
    private static readonly Color Orange = Color.FromArgb(217, 119, 6);
    private static readonly Color Red = Color.FromArgb(198, 40, 40);
    private static readonly Color Purple = Color.FromArgb(123, 79, 166);
    private static readonly Color GrayTag = Color.FromArgb(130, 152, 163);

    private readonly ScriptRunner _runner = new();
    private readonly SegmentedControl _routeSeg = new();
    private readonly BadgeControl _badge = new();
    private readonly Label _heroTitle = new();
    private readonly Label _heroSub = new();
    private readonly Label _statPass = new();
    private readonly Label _statWarn = new();
    private readonly Label _statBlock = new();
    private readonly Label _statUnknown = new();
    private readonly TabLabel _tabCheck = new();
    private readonly TabLabel _tabMatrix = new();
    private readonly Panel _listPanel = new();
    private readonly Panel _matrixPanel = new();
    private readonly RoundedPanel _contentCard = new();
    private readonly RoundedPanel _logDrawer = new();
    private readonly Label _logLatest = new();
    private readonly Button _logToggle = new();
    private readonly TextBox _log = new();
    private readonly RoundedButton _btnCheck = new();
    private readonly RoundedButton _btnFix = new();
    private readonly RoundedButton _btnReport = new();
    private readonly RoundedButton _btnLogs = new();
    private readonly ToolTip _tip = new();
    private bool _logExpanded;
    private bool _busy;
    private string? _lastReportHtml;
    private List<CheckItem>? _lastChecks;
    private Control? _matrixContent;

    public MainForm()
    {
        Text = $"eNSP 自查自修复 v{ScriptHost.Version}";
        Width = 1180;
        Height = 820;
        MinimumSize = new Size(980, 700);
        StartPosition = FormStartPosition.CenterScreen;
        BackColor = Bg;
        Font = new Font("Microsoft YaHei UI", 9.5f);
        AutoScaleMode = AutoScaleMode.Dpi;
        try { Icon = Icon.ExtractAssociatedIcon(Application.ExecutablePath); } catch { }

        BuildLayout();
        WireRunner();
        SetTier(0);
        ShowPlaceholder();
        Load += (_, _) => OnLoadInit();
    }

    private void BuildLayout()
    {
        var root = new TableLayoutPanel
        {
            Dock = DockStyle.Fill,
            ColumnCount = 1,
            RowCount = 6,
            Padding = new Padding(28, 18, 28, 14),
            BackColor = Bg,
        };
        root.RowStyles.Add(new RowStyle(SizeType.Absolute, 92));
        root.RowStyles.Add(new RowStyle(SizeType.Absolute, 152));
        root.RowStyles.Add(new RowStyle(SizeType.Absolute, 44));
        root.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
        root.RowStyles.Add(new RowStyle(SizeType.AutoSize));
        root.RowStyles.Add(new RowStyle(SizeType.Absolute, 72));
        Controls.Add(root);

        root.Controls.Add(BuildHeader(), 0, 0);
        root.Controls.Add(BuildHero(), 0, 1);
        root.Controls.Add(BuildTabs(), 0, 2);
        root.Controls.Add(BuildContent(), 0, 3);
        root.Controls.Add(BuildLogDrawer(), 0, 4);
        root.Controls.Add(BuildFooter(), 0, 5);
    }

    private Control BuildHeader()
    {
        var panel = new TableLayoutPanel
        {
            Dock = DockStyle.Fill, ColumnCount = 2, RowCount = 1, BackColor = Bg,
            Margin = new Padding(0, 0, 0, 6),
        };
        panel.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
        panel.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 430));

        var left = new FlowLayoutPanel
        {
            Dock = DockStyle.Fill, FlowDirection = FlowDirection.LeftToRight,
            WrapContents = false, BackColor = Bg,
        };
        left.Controls.Add(new LogoControl { Width = 64, Height = 64, Margin = new Padding(0, 4, 16, 0) });
        var titles = new FlowLayoutPanel
        {
            FlowDirection = FlowDirection.TopDown, WrapContents = false,
            AutoSize = true, BackColor = Bg, Margin = new Padding(0, 6, 0, 0),
        };
        titles.Controls.Add(new Label
        {
            Text = $"eNSP 自查自修复  v{ScriptHost.Version}",
            Font = new Font("Microsoft YaHei UI", 19f, FontStyle.Bold),
            ForeColor = Ink, AutoSize = true, Margin = new Padding(0),
        });
        titles.Controls.Add(new Label
        {
            Text = "Windows 更新后 AR 报错 40 · 自动检测与修复",
            Font = new Font("Microsoft YaHei UI", 10.5f),
            ForeColor = Muted, AutoSize = true, Margin = new Padding(2, 4, 0, 0),
        });
        left.Controls.Add(titles);
        panel.Controls.Add(left, 0, 0);

        var right = new FlowLayoutPanel
        {
            Dock = DockStyle.Fill, FlowDirection = FlowDirection.TopDown,
            WrapContents = false, BackColor = Bg,
        };
        right.Controls.Add(new Label
        {
            Text = "修复路线（按已装 VirtualBox 版本自动判定）",
            Font = new Font("Microsoft YaHei UI", 9.5f), ForeColor = Muted,
            AutoSize = true, Margin = new Padding(58, 2, 0, 6),
        });
        _routeSeg.Width = 416;
        _routeSeg.Height = 44;
        _routeSeg.Items = new[] { "自动判定", "原版路线", "垫片路线" };
        _routeSeg.SelectedIndex = 0;
        right.Controls.Add(_routeSeg);
        panel.Controls.Add(right, 1, 0);
        return panel;
    }

    private Control BuildHero()
    {
        var card = new RoundedPanel
        {
            Dock = DockStyle.Fill, Radius = 18, Margin = new Padding(0, 6, 0, 10),
            Padding = new Padding(30, 14, 26, 14),
        };
        var layout = new TableLayoutPanel
        {
            Dock = DockStyle.Fill, ColumnCount = 3, RowCount = 1, BackColor = Color.White,
        };
        layout.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 96));
        layout.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
        layout.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 360));

        _badge.Width = 80;
        _badge.Height = 80;
        _badge.Margin = new Padding(0, 12, 0, 0);
        layout.Controls.Add(_badge, 0, 0);

        var texts = new FlowLayoutPanel
        {
            Dock = DockStyle.Fill, FlowDirection = FlowDirection.TopDown,
            WrapContents = false, BackColor = Color.White,
        };
        _heroTitle.Font = new Font("Microsoft YaHei UI", 20f, FontStyle.Bold);
        _heroTitle.AutoSize = true;
        _heroTitle.Margin = new Padding(0, 16, 0, 6);
        _heroSub.Font = new Font("Microsoft YaHei UI", 10.5f);
        _heroSub.ForeColor = Muted;
        _heroSub.AutoSize = true;
        _heroSub.Margin = new Padding(2, 0, 0, 0);
        texts.Controls.Add(_heroTitle);
        texts.Controls.Add(_heroSub);
        layout.Controls.Add(texts, 1, 0);

        var stats = new FlowLayoutPanel
        {
            Dock = DockStyle.Fill, FlowDirection = FlowDirection.LeftToRight,
            WrapContents = false, BackColor = Color.White,
        };
        stats.Controls.Add(MakeStat(_statPass, "通过", GreenDark));
        stats.Controls.Add(MakeStat(_statWarn, "警告", Orange));
        stats.Controls.Add(MakeStat(_statBlock, "阻断", Ink));
        stats.Controls.Add(MakeStat(_statUnknown, "未知", Ink));
        layout.Controls.Add(stats, 2, 0);

        card.Controls.Add(layout);
        return card;
    }

    private static Control MakeStat(Label value, string caption, Color valueColor)
    {
        var box = new RoundedPanel
        {
            Width = 80, Height = 96, Radius = 14,
            FillColor = Color.FromArgb(244, 248, 250),
            BackColor = Color.White,
            BorderColor = Color.FromArgb(225, 234, 239),
            Margin = new Padding(8, 6, 0, 6),
            Padding = new Padding(0, 8, 0, 8),
        };
        var flow = new FlowLayoutPanel
        {
            Location = new Point(6, 14), Size = new Size(68, 68),
            FlowDirection = FlowDirection.TopDown,
            WrapContents = false, BackColor = Color.FromArgb(244, 248, 250),
        };
        value.Text = "–";
        value.Font = new Font("Microsoft YaHei UI", 20f, FontStyle.Bold);
        value.ForeColor = valueColor;
        value.Width = 68;
        value.Height = 40;
        value.TextAlign = ContentAlignment.MiddleCenter;
        value.Margin = new Padding(0);
        var cap = new Label
        {
            Text = caption, Font = new Font("Microsoft YaHei UI", 9.5f),
            ForeColor = Muted, Width = 68, Height = 24, TextAlign = ContentAlignment.MiddleCenter,
            Margin = new Padding(0, 2, 0, 0),
        };
        flow.Controls.Add(value);
        flow.Controls.Add(cap);
        box.Controls.Add(flow);
        return box;
    }

    private Control BuildTabs()
    {
        var panel = new FlowLayoutPanel
        {
            Dock = DockStyle.Fill, FlowDirection = FlowDirection.LeftToRight,
            WrapContents = false, BackColor = Bg, Margin = new Padding(4, 4, 0, 0),
        };
        _tabCheck.Text = "自查结果";
        _tabCheck.Selected = true;
        _tabCheck.Click += (_, _) => SelectTab(true);
        _tabMatrix.Text = "版本矩阵与路线说明";
        _tabMatrix.Click += (_, _) => SelectTab(false);
        panel.Controls.Add(_tabCheck);
        panel.Controls.Add(_tabMatrix);
        return panel;
    }

    private void SelectTab(bool check)
    {
        _tabCheck.Selected = check;
        _tabMatrix.Selected = !check;
        _listPanel.Visible = check;
        _matrixPanel.Visible = !check;
        if (!check) LayoutMatrixContent();
    }

    private void LayoutMatrixContent()
    {
        if (_matrixContent == null) return;
        var w = Math.Max(600, _matrixPanel.ClientSize.Width - SystemInformation.VerticalScrollBarWidth - 4);
        _matrixContent.Location = new Point(0, 0);
        _matrixContent.Width = w;
        _matrixPanel.AutoScrollMinSize = new Size(w, _matrixContent.Height);
    }

    private Control BuildContent()
    {
        _contentCard.Dock = DockStyle.Fill;
        _contentCard.Radius = 18;
        _contentCard.Margin = new Padding(0, 0, 0, 12);
        _contentCard.Padding = new Padding(10, 8, 10, 8);

        _listPanel.Dock = DockStyle.Fill;
        _listPanel.AutoScroll = true;
        _listPanel.BackColor = Color.White;
        _contentCard.Controls.Add(_listPanel);

        _matrixPanel.Dock = DockStyle.Fill;
        _matrixPanel.AutoScroll = true;
        _matrixPanel.BackColor = Color.White;
        _matrixPanel.Visible = false;
        _matrixContent = BuildMatrixContent();
        _matrixPanel.Controls.Add(_matrixContent);
        // 路线页内容总高约 686px > 内容区可视高，必须靠 AutoScroll 滚动；
        // 内容宽度随面板走、高度固定为行高总和，否则卡片被挤到下方看不见（v7.4.0 真机问题）
        _matrixPanel.Resize += (_, _) => LayoutMatrixContent();
        _contentCard.Controls.Add(_matrixPanel);
        return _contentCard;
    }


    /// <summary>版本矩阵页签：原版/垫片两张路线卡 + 切换方法 + 分级说明。</summary>
    private Control BuildMatrixContent()
    {
        var root = new TableLayoutPanel
        {
            Dock = DockStyle.None, Anchor = AnchorStyles.Top | AnchorStyles.Left,
            ColumnCount = 1, RowCount = 3, AutoSize = false,
            Height = 64 + 392 + 210 + 20,
            BackColor = Color.White, Padding = new Padding(14, 10, 14, 10),
        };
        root.RowStyles.Add(new RowStyle(SizeType.Absolute, 64));
        root.RowStyles.Add(new RowStyle(SizeType.Absolute, 392));
        root.RowStyles.Add(new RowStyle(SizeType.Absolute, 210));

        root.Controls.Add(new Label
        {
            Text = "为什么有两条路线？原版 eNSP 经 tools\\VBox52.dll 等版本锁定的 VirtualBox DLL 调用虚拟机，" +
                   "VirtualBox 6/7 接口已变、原版直接报不支持。要么留在 5.2（原版路线），要么用垫片翻译（垫片路线）。" +
                   "新版组件不是原版直接支持，两条路线的组件不要混装。",
            Font = new Font("Microsoft YaHei UI", 10f), ForeColor = Muted,
            Dock = DockStyle.Fill, TextAlign = ContentAlignment.MiddleLeft,
        }, 0, 0);

        var cards = new TableLayoutPanel
        {
            Dock = DockStyle.Fill, ColumnCount = 2, RowCount = 1, BackColor = Color.White,
        };
        cards.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 50));
        cards.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 50));
        cards.Controls.Add(BuildRouteCard(
            "原版路线（默认推荐）", Green,
            "组件组合\n" +
            "• VirtualBox 5.2.44（官方配套 4.2.x–5.2.x）\n" +
            "• Wireshark 2.6.6（华为官方配套）\n" +
            "• WinPcap 4.1.3 真版；不装 Npcap（兼容模式会顶掉真 WinPcap）\n" +
            "• eNSP 1.3 最后安装\n\n" +
            "适用人群：只想把原版 eNSP 跑起来做实验/考试，不依赖 WSL2/Docker 的人。\n\n" +
            "代价：必须关 VBS/Hyper-V 并重启，期间 WSL2、Docker、Windows 沙盒暂时不能用；" +
            "5.2.44 在新版 Windows 11（如 26H2）无官方支持，靠实测可用；可回滚恢复 VBS。" +
            "另有已知蓝屏风险：5.2 老驱动偶发兼容性蓝屏（真机 d1 实锤），自查「蓝屏历史」会警告（不降档）。\n\n" +
            "本程序支持：自查按此矩阵判定，一键修复无人值守自动处理（含关 VBS 自动重启续跑）。",
            "切换到原版路线", 1), 0, 0);
        cards.Controls.Add(BuildRouteCard(
            "垫片路线（可选后路）", Purple,
            "组件组合\n" +
            "• VirtualBox 7.2.x（核对时最新稳定 7.2.24）+ ensp-vbox-shim 垫片\n" +
            "• Wireshark 5.0.0（自带 Npcap 1.89）；Npcap 1.90 亦可\n" +
            "• 不需要 WinPcap；eNSP 1.3 + 垫片\n\n" +
            "适用人群：必须保留 WSL2/Hyper-V、或原版 5.2 驱动已被系统彻底堵死的人。\n\n" +
            "代价：第三方二进制补丁（改 VAR_Plugin.dll、版本伪装），非华为/Oracle 官方，可能被杀毒拦截、" +
            "后续更新可能失效；Hyper-V 之上单台 AR 启动约 3–5 分钟；未经真机验证。" +
            "换新驱动后蓝屏多为其他驱动所致，自查「蓝屏历史」同样警告并给排查方向。\n\n" +
            "本程序只说明、不自动装垫片。手动：装官方 VirtualBox 7.2.x + eNSP → 只从 " +
            "github.com/lbxaaa/ensp-vbox-shim Releases 取整合包 → 备份 eNSP 目录 → 双击其安装.bat → " +
            "跑其环境检查.bat → 单台 AR 验证；还原用其卸载.bat。",
            "切换到垫片路线", 2), 1, 0);
        root.Controls.Add(cards, 0, 1);

        root.Controls.Add(new Label
        {
            Text = "怎么切换路线：点窗口右上角胶囊「自动判定 / 原版路线 / 垫片路线」，再点「开始自查」，判定与修复即按所选路线矩阵执行；" +
                   "自动判定按已装 VirtualBox 版本选择（5.2.x→原版，7.2.x→垫片）。切换路线本身不装/不卸任何软件，" +
                   "真正换组件需按 L3 提示卸载旧版、重启、装目标版，不要混装。\n\n" +
                   "修复分级：L1 低风险自动修（Host-Only 网卡/IP、*_Base 绑定名、残留进程）· " +
                   "L2 需重启（关 VBS/HVCI，重启后自动续跑）· L3 需下载安装（目标版本+官方链接）· " +
                   "L4 需手动（BIOS 虚拟化、幽灵网卡实例、驱动签名；无人值守跳过并在报告列明）；" +
                   "蓝屏历史（近30天）为警告项：不计阻断、不影响档位，无人值守不处理、只在报告列明。\n\n" +
                   "免责声明：本工具非华为官方工具，与华为/eNSP 无隶属关系；修改系统设置风险自担，每步均有回滚说明。完整双路线详解见仓库 docs/路线说明.md。",
            Font = new Font("Microsoft YaHei UI", 10f), ForeColor = Ink,
            Dock = DockStyle.Fill, TextAlign = ContentAlignment.TopLeft,
            Padding = new Padding(4, 14, 4, 0),
        }, 0, 2);
        return root;
    }

    private Control BuildRouteCard(string title, Color accent, string body,
        string switchText, int routeIndex)
    {
        var card = new RoundedPanel
        {
            Dock = DockStyle.Fill, Radius = 16,
            Margin = new Padding(6, 4, 6, 4), Padding = new Padding(20, 16, 20, 14),
            FillColor = Color.FromArgb(248, 251, 252),
        };
        var layout = new TableLayoutPanel
        {
            Dock = DockStyle.Fill, ColumnCount = 1, RowCount = 3,
            BackColor = Color.FromArgb(248, 251, 252),
        };
        layout.RowStyles.Add(new RowStyle(SizeType.Absolute, 40));
        layout.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
        layout.RowStyles.Add(new RowStyle(SizeType.Absolute, 52));
        layout.Controls.Add(new Label
        {
            Text = title, Font = new Font("Microsoft YaHei UI", 14f, FontStyle.Bold),
            ForeColor = accent, Dock = DockStyle.Fill,
            TextAlign = ContentAlignment.MiddleLeft,
        }, 0, 0);
        layout.Controls.Add(new Label
        {
            Text = body, Font = new Font("Microsoft YaHei UI", 10f),
            ForeColor = Ink, Dock = DockStyle.Fill,
            TextAlign = ContentAlignment.TopLeft,
        }, 0, 1);
        var btn = new RoundedButton
        {
            Text = switchText, ButtonKind = RoundedButton.Kind.Secondary,
            Width = 190, Height = 44, Margin = new Padding(0, 4, 0, 0),
        };
        btn.Click += (_, _) =>
        {
            _routeSeg.SelectedIndex = routeIndex;
            _routeSeg.Invalidate();
            SelectTab(true);
            AppendLog($"已切换到{(routeIndex == 1 ? "原版" : "垫片")}路线，点「开始自查」按该路线矩阵判定。");
        };
        layout.Controls.Add(btn, 0, 2);
        card.Controls.Add(layout);
        return card;
    }

    private Control BuildLogDrawer()
    {
        _logDrawer.Dock = DockStyle.Fill;
        _logDrawer.Radius = 14;
        _logDrawer.Height = 72;
        _logDrawer.Margin = new Padding(0, 0, 0, 10);
        _logDrawer.Padding = new Padding(18, 6, 14, 6);

        var layout = new TableLayoutPanel
        {
            Dock = DockStyle.Fill, ColumnCount = 1, RowCount = 3, BackColor = Color.White,
        };
        layout.RowStyles.Add(new RowStyle(SizeType.Absolute, 34));
        layout.RowStyles.Add(new RowStyle(SizeType.Absolute, 22));
        layout.RowStyles.Add(new RowStyle(SizeType.Percent, 100));

        var head = new TableLayoutPanel
        {
            Dock = DockStyle.Fill, ColumnCount = 2, RowCount = 1, BackColor = Color.White,
        };
        head.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
        head.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 84));
        head.Controls.Add(new Label
        {
            Text = "● 运行日志", Font = new Font("Microsoft YaHei UI", 10f, FontStyle.Bold),
            ForeColor = Ink, Dock = DockStyle.Fill, TextAlign = ContentAlignment.MiddleLeft,
        }, 0, 0);
        _logToggle.Text = "展开 ▾";
        _logToggle.FlatStyle = FlatStyle.Flat;
        _logToggle.FlatAppearance.BorderSize = 0;
        _logToggle.ForeColor = Muted;
        _logToggle.Font = new Font("Microsoft YaHei UI", 10f);
        _logToggle.Dock = DockStyle.Fill;
        _logToggle.Cursor = Cursors.Hand;
        _logToggle.Click += (_, _) => SetLogExpanded(!_logExpanded);
        head.Controls.Add(_logToggle, 1, 0);
        layout.Controls.Add(head, 0, 0);
        _logLatest.Font = new Font("Microsoft YaHei UI", 9.5f);
        _logLatest.ForeColor = Muted;
        _logLatest.Dock = DockStyle.Fill;
        _logLatest.TextAlign = ContentAlignment.MiddleLeft;
        _logLatest.AutoEllipsis = true;
        _logLatest.Margin = new Padding(16, 0, 8, 0);
        layout.Controls.Add(_logLatest, 0, 1);

        _log.Multiline = true;
        _log.ReadOnly = true;
        _log.ScrollBars = ScrollBars.Vertical;
        _log.Dock = DockStyle.Fill;
        _log.Font = new Font("Consolas", 9f);
        _log.BackColor = Color.FromArgb(30, 36, 40);
        _log.ForeColor = Color.Gainsboro;
        _log.BorderStyle = BorderStyle.None;
        _log.Visible = false;
        layout.Controls.Add(_log, 0, 2);

        _logDrawer.Controls.Add(layout);
        return _logDrawer;
    }

    private void SetLogExpanded(bool expanded)
    {
        _logExpanded = expanded;
        _log.Visible = expanded;
        _logLatest.Visible = !expanded;
        _logDrawer.Height = expanded ? 180 : 72;
        _logToggle.Text = expanded ? "收起 ▴" : "展开 ▾";
        if (expanded)
        {
            _log.SelectionStart = _log.TextLength;
            _log.ScrollToCaret();
        }
    }

    private Control BuildFooter()
    {
        var panel = new TableLayoutPanel
        {
            Dock = DockStyle.Fill, ColumnCount = 2, RowCount = 1, BackColor = Bg,
            Margin = new Padding(0, 2, 0, 0),
        };
        panel.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
        panel.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 380));

        var left = new FlowLayoutPanel
        {
            Dock = DockStyle.Fill, FlowDirection = FlowDirection.LeftToRight,
            WrapContents = false, BackColor = Bg,
        };
        SetupButton(_btnCheck, "开始自查", RoundedButton.Kind.Primary, 168,
            async (_, _) => await RunScriptAsync(checkOnly: true));
        SetupButton(_btnFix, "一键修复", RoundedButton.Kind.Secondary, 168,
            async (_, _) => await RunUnattendedAsync());
        SetupButton(_btnReport, "查看报告", RoundedButton.Kind.Text, 110, (_, _) => OpenReport());
        SetupButton(_btnLogs, "打开日志目录", RoundedButton.Kind.Text, 140,
            (_, _) => OpenFolder(Path.Combine(ScriptHost.ScriptsDir, "logs")));
        _btnReport.Enabled = false;
        left.Controls.AddRange(new Control[] { _btnCheck, _btnFix, _btnReport, _btnLogs });
        panel.Controls.Add(left, 0, 0);

        panel.Controls.Add(new Label
        {
            Text = "🛡 已以管理员权限运行（关 VBS / 建网卡 / 装组件需要）",
            Font = new Font("Microsoft YaHei UI", 9.5f), ForeColor = Muted,
            Dock = DockStyle.Fill, TextAlign = ContentAlignment.MiddleRight,
        }, 1, 0);
        return panel;
    }

    private static void SetupButton(RoundedButton b, string text, RoundedButton.Kind kind,
        int width, EventHandler onClick)
    {
        b.Text = text;
        b.ButtonKind = kind;
        b.Width = width;
        b.Height = 52;
        b.Margin = new Padding(0, 6, 14, 6);
        b.Click += onClick;
    }

private void OnLoadInit()
{
try
{
ScriptHost.EnsureScriptsExtracted();
AppendLog($"脚本已释放到 {ScriptHost.ScriptsDir}（v{ScriptHost.Version}）");
}
catch (Exception ex)
{
AppendLog($"脚本释放失败：{ex.Message}");
MessageBox.Show($"脚本释放失败：{ex.Message}\n请确认以管理员身份运行。", "eNSP 自查自修复",
MessageBoxButtons.OK, MessageBoxIcon.Error);
}
AppendLog(IsAdmin()
? "已以管理员权限运行（修复关 VBS/建网卡/装组件需要）。"
: "警告：当前非管理员，修复可能失败。请右键以管理员身份运行。");
AppendLog("点「开始自查」先看逐项状态；「一键修复」为无人值守，总确认一次后全程自动执行。");
}

private static bool IsAdmin()
{
try
{
using var id = WindowsIdentity.GetCurrent();
return new WindowsPrincipal(id).IsInRole(WindowsBuiltInRole.Administrator);
}
catch { return false;}
}

private string SelectedRoute() => _routeSeg.SelectedIndex switch
{
1 => "Original",
2 => "Shim",
_ => "Auto",
};

private void WireRunner()
{
_runner.OutputLine += line => BeginInvoke(() => AppendLog(line));
_runner.TierReported += tier => BeginInvoke(() => SetTier(tier));
_runner.ReportReady += (json, html) => BeginInvoke(() =>
{
_lastReportHtml = html;
_btnReport.Enabled = true;
try
{
var (tier, checks) = ScriptRunner.LoadReport(json);
SetTier(tier);
_lastChecks = checks;
FillList(checks);
}
catch (Exception ex) { AppendLog($"报告解析失败：{ex.Message}");}
});
_runner.WaitReboot += () => BeginInvoke(() =>
MessageBox.Show(
"检测到待重启状态：关 VBS 已写入但还没重启。\n必须整机重启才生效，重启登录后自动续跑。\n重启前反复试 AR 没用（还没生效）。",
"需要重启", MessageBoxButtons.OK, MessageBoxIcon.Warning));
// 无人值守下脚本不发确认标记；以下为兜底（非无人值守路径）
_runner.ConfirmRequested += req =>
{
var result = false;
Invoke(() =>
{
var text = $"将做什么：{req.What}\n\n影响：{req.Impact}\n\n回滚：{req.Rollback}\n\n执行这一步吗？（选「否」跳过）";
result = MessageBox.Show(text, $"[{req.Level}] {req.Title}",
MessageBoxButtons.YesNo, MessageBoxIcon.Question) == DialogResult.Yes;
});
return result;
};
_runner.RestartRequested += req =>
{
var result = false;
Invoke(() =>
{
var text =
"关 VBS 已写入，必须整机重启才生效。\n\n" +
$"影响：{req.Impact}\n\n回滚：{req.Rollback}\n\n" +
"选「是」：60 秒后重启（可在 60 秒内运行 shutdown /a 取消），重启登录后自动续跑。\n" +
"选「否」：稍后手动重启，状态与续跑项已保留。";
result = MessageBox.Show(text, "必须重启", MessageBoxButtons.YesNo,
MessageBoxIcon.Warning) == DialogResult.Yes;
});
return result;
};
}

private async Task RunUnattendedAsync()
{
if (_busy || _runner.IsRunning) return;
// 只修应该修的：已有自查结果且无阻断项时直接提示，不空跑；
// 通过项不重跑不重装，警告项（Python 环境/蓝屏历史等）仅提示，不处理。
if (_lastChecks != null)
{
var fixable = _lastChecks.Count(c =>
c.Status is "AutoFix" or "NeedRestart" or "NeedInstall");
if (fixable == 0)
{
var warns = _lastChecks.Where(c => c.Status == "Warn")
.Select(c => c.Name).ToList();
var manuals = _lastChecks.Count(c => c.Status == "Manual");
AppendLog("一键修复：无可自动修的阻断项，无需修复（通过项不重跑，警告项仅提示、不处理）。");
MessageBox.Show(
"无需修复：自查没有可自动修的阻断项。\n\n" +
"• 通过项不会重跑、不会重装\n" +
(warns.Count > 0
? $"• 警告项仅提示，不处理：{string.Join("、", warns)}\n"
: "") +
(manuals > 0
? $"• 另有 {manuals} 项需手动，按自查列表里的办法处理\n"
: "") +
"\n直接开 eNSP 单台 AR 实测即可。",
"无需修复", MessageBoxButtons.OK, MessageBoxIcon.Information);
return;
}
}
using var dialog = new UnattendedConfirmDialog(SelectedRoute());
if (dialog.ShowDialog(this)!= DialogResult.OK) return;
SetLogExpanded(true);
await RunScriptAsync(checkOnly: false, unattended: true);
}

private async Task RunScriptAsync(bool checkOnly, bool unattended = false)
{
if (_busy || _runner.IsRunning) return;
SetBusy(true);
if (checkOnly) SetLogExpanded(false);
SetStage(checkOnly? "正在自查，请稍候…": "无人值守修复进行中，全程自动执行，请勿关机…");
AppendLog(checkOnly? "==== 开始自查 ====": "==== 开始无人值守修复（已总确认）====");
try
{
var exit = await _runner.RunAsync(checkOnly, SelectedRoute(), unattended);
AppendLog($"==== 结束，退出码 {exit}（0=一档 1=二档可修复 2=三档阻断较多 10=需重启续跑）====");
if (!checkOnly && exit == 0)
AppendLog("最后一步（必须人工确认）：开 eNSP 只启动一台 AR2220，能进 <Huawei> 命令行，再拖一台交换机互联 ping 通，才算修好。");
if (!checkOnly && exit == 10)
AppendLog("已安排重启续跑：重启登录后脚本自动继续完成剩余修复并生成报告，GUI 不会自动拉起，完成后重新打开本程序自查确认。");
}
catch (Exception ex)
{
AppendLog($"运行失败：{ex.Message}");
MessageBox.Show($"运行失败：{ex.Message}", "eNSP 自查自修复",
MessageBoxButtons.OK, MessageBoxIcon.Error);
}
finally
{
SetBusy(false);
if (checkOnly) SetLogExpanded(false);
}
}

private void SetBusy(bool busy)
{
_busy = busy;
_btnCheck.Enabled =!busy;
_btnFix.Enabled =!busy;
_routeSeg.Enabled =!busy;
UseWaitCursor = busy;
}

private void SetStage(string text) => _heroSub.Text = text;

private void SetTier(int tier)
{
switch (tier)
{
case 1:
_badge.SetState("✓", Green);
_heroTitle.Text = "一档 · 可直接用";
_heroTitle.ForeColor = GreenDark;
_heroSub.Text = "静态自查无阻断，仍需开 eNSP 单台 AR 进命令行实测确认。";
break;
case 2:
_badge.SetState("!", Orange);
_heroTitle.Text = "二档 · 可修复后用";
_heroTitle.ForeColor = Orange;
_heroSub.Text = "存在可自动修复或需重启/安装的项，点「一键修复」无人值守处理。";
break;
case 3:
_badge.SetState("×", Red);
_heroTitle.Text = "三档 · 阻断较多";
_heroTitle.ForeColor = Red;
_heroSub.Text = "阻断项较多，先看逐项办法；需手动项无人值守会跳过并在报告列明。";
break;
default:
_badge.SetState("?", GrayTag);
_heroTitle.Text = "尚未自查";
_heroTitle.ForeColor = Ink;
_heroSub.Text = "点「开始自查」检测这台电脑能否装/跑原版 eNSP。";
break;
}
}

private void ShowPlaceholder()
{
_listPanel.Controls.Clear();
_listPanel.Controls.Add(new Label
{
Text = "尚未自查。点下方「开始自查」，逐项结果会显示在这里。",
Font = new Font("Microsoft YaHei UI", 11f), ForeColor = Muted,
Dock = DockStyle.Top, Height = 64, TextAlign = ContentAlignment.MiddleCenter,
});
}

private void FillList(List<CheckItem> checks)
{
_listPanel.SuspendLayout();
_listPanel.Controls.Clear();
var pass = checks.Count(c => c.Status == "Pass");
var warn = checks.Count(c => c.Status == "Warn");
var unknown = checks.Count(c => c.Status == "Unknown");
// 警告（如蓝屏历史）单独统计：不计阻断、不影响一档结论
_statPass.Text = pass.ToString();
_statWarn.Text = warn.ToString();
_statBlock.Text = (checks.Count - pass - warn - unknown).ToString();
_statUnknown.Text = unknown.ToString();

var y = 0;
foreach (var c in checks)
{
var (symbol, color, tag) = c.Status switch
{
"Pass" => ("✓", Green, "通过"),
"Warn" => ("!", Orange, "警告 · L4"),
"AutoFix" => ("↻", Blue, "L1 可自动修"),
"NeedRestart" => ("↻", Orange, "L2 需重启"),
"NeedInstall" => ("↓", Purple, "L3 需下载安装"),
"Manual" => ("!", Red, "L4 需手动"),
_ => ("?", GrayTag, "未知"),
};
var row = new CheckRow
{
Title = c.Name, Evidence = c.Evidence, TagText = tag,
Symbol = symbol, Accent = color,
Left = 6, Top = y, Height = 58,
Width = Math.Max(600, _listPanel.ClientSize.Width - 28),
Anchor = AnchorStyles.Top | AnchorStyles.Left | AnchorStyles.Right,
};
var tip = string.IsNullOrWhiteSpace(c.Action)
? c.Evidence
: $"{c.Evidence}\n办法：{c.Action}";
_tip.SetToolTip(row, tip);
_listPanel.Controls.Add(row);
y += 58;
}
_listPanel.ResumeLayout();
}

private void AppendLog(string line)
{
_log.AppendText(line + Environment.NewLine);
var trimmed = line.Trim();
if (trimmed.Length > 0) _logLatest.Text = trimmed;
}

private void OpenReport()
{
if (_lastReportHtml!= null && File.Exists(_lastReportHtml))
Process.Start(new ProcessStartInfo(_lastReportHtml) { UseShellExecute = true});
else
MessageBox.Show("还没有报告，先跑一次自查。", "eNSP 自查自修复",
MessageBoxButtons.OK, MessageBoxIcon.Information);
}

private static void OpenFolder(string path)
{
Directory.CreateDirectory(path);
Process.Start(new ProcessStartInfo(path) { UseShellExecute = true});
}

}

/// <summary>无人值守总确认：只弹一次，列清将自动执行的全部事项。</summary>
internal sealed class UnattendedConfirmDialog: Form
{
public UnattendedConfirmDialog(string route)
{
Text = "无人值守修复 · 总确认";
Width = 640;
Height = 560;
MinimumSize = new Size(560, 480);
StartPosition = FormStartPosition.CenterParent;
BackColor = Color.White;
Font = new Font("Microsoft YaHei UI", 10f);
AutoScaleMode = AutoScaleMode.Dpi;
MaximizeBox = false;
MinimizeBox = false;

var routeText = route switch
{
"Original" => "原版路线（VirtualBox 5.2.44 + Wireshark 2.6.6 + WinPcap）",
"Shim" => "垫片路线（VirtualBox 7.2.x + 新组件；垫片本身不自动装，只给说明）",
_ => "自动判定路线（按已装 VirtualBox 版本）",
};
var body = new Label
{
Dock = DockStyle.Fill,
Padding = new Padding(26, 20, 26, 8),
ForeColor = Color.FromArgb(28, 43, 51),
Text =
$"路线：{routeText}\n\n" +
"点「开始无人值守修复」后全程不再弹窗。只修应该修的阻断项，通过项不重跑、不重装；" +
"警告项（Python 环境、蓝屏历史等无影响的）仅提示，不处理。将自动执行：\n\n" +
"• L1 自动修：Host-Only 网卡创建/IP 设回 192.168.56.1、*_Base 绑定名备份后改、残留进程清理\n" +
"• L3 下载安装：缺失/版本不对的组件从官方直链下载并安装（装驱动可能短暂断网）\n" +
"• L2 关 VBS（原版路线需要时）：备份后写入，并自动重启——60 秒倒计时，期间可运行 shutdown /a 取消；" +
"重启会关闭当前所有程序，请先保存工作。重启后 WSL2/Docker/沙盒暂时不能用\n" +
"• 重启登录后自动续跑完成剩余修复并生成报告（GUI 不会自动拉起，完成后重新打开本程序自查确认）\n\n" +
"不会自动做的：L4 需手动项（BIOS 开虚拟化、幽灵网卡实例清理）跳过并在报告中列明，不假装修好；" +
"警告项仅提示，不处理（Python 环境、蓝屏历史等），不影响档位结论、只在报告列明。\n\n" +
"每步都有备份可回滚：绑定名用 05 还原、VBS 用 03 回滚、软件可卸载+还原点。",
};
Controls.Add(body);

var footer = new FlowLayoutPanel
{
Dock = DockStyle.Bottom, Height = 76, FlowDirection = FlowDirection.RightToLeft,
Padding = new Padding(20, 10, 20, 14), BackColor = Color.White,
};
var btnStart = new RoundedButton
{
Text = "开始无人值守修复", ButtonKind = RoundedButton.Kind.Primary,
Width = 210, Height = 50, DialogResult = DialogResult.OK,
};
var btnCancel = new RoundedButton
{
Text = "取消", ButtonKind = RoundedButton.Kind.Secondary,
Width = 110, Height = 50, DialogResult = DialogResult.Cancel,
Margin = new Padding(0, 0, 14, 0),
};
footer.Controls.Add(btnStart);
footer.Controls.Add(btnCancel);
Controls.Add(footer);
AcceptButton = btnStart;
CancelButton = btnCancel;
}
}
