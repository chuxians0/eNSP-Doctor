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
    private readonly Label _statBlock = new();
    private readonly Label _statUnknown = new();
    private readonly TabLabel _tabCheck = new();
    private readonly TabLabel _tabMatrix = new();
    private readonly Panel _listPanel = new();
    private readonly TextBox _matrixBox = new();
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

    public MainForm()
    {
        Text = $"eNSP 自查自修复 v{ScriptHost.Version}";
        Width = 1180;
        Height = 780;
        MinimumSize = new Size(980, 660);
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
        root.RowStyles.Add(new RowStyle(SizeType.Absolute, 132));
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
            Padding = new Padding(30, 18, 26, 18),
        };
        var layout = new TableLayoutPanel
        {
            Dock = DockStyle.Fill, ColumnCount = 3, RowCount = 1, BackColor = Color.White,
        };
        layout.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 96));
        layout.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
        layout.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 330));

        _badge.Width = 80;
        _badge.Height = 80;
        _badge.Margin = new Padding(0, 4, 0, 0);
        layout.Controls.Add(_badge, 0, 0);

        var texts = new FlowLayoutPanel
        {
            Dock = DockStyle.Fill, FlowDirection = FlowDirection.TopDown,
            WrapContents = false, BackColor = Color.White,
        };
        _heroTitle.Font = new Font("Microsoft YaHei UI", 20f, FontStyle.Bold);
        _heroTitle.AutoSize = true;
        _heroTitle.Margin = new Padding(0, 8, 0, 4);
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
            Width = 96, Height = 86, Radius = 14,
            FillColor = Color.FromArgb(244, 248, 250),
            BackColor = Color.White,
            BorderColor = Color.FromArgb(225, 234, 239),
            Margin = new Padding(10, 0, 0, 0),
            Padding = new Padding(0, 10, 0, 6),
        };
        var flow = new FlowLayoutPanel
        {
            Location = new Point(6, 8), Size = new Size(84, 70),
            FlowDirection = FlowDirection.TopDown,
            WrapContents = false, BackColor = Color.FromArgb(244, 248, 250),
        };
        value.Text = "–";
        value.Font = new Font("Microsoft YaHei UI", 20f, FontStyle.Bold);
        value.ForeColor = valueColor;
        value.Width = 84;
        value.TextAlign = ContentAlignment.MiddleCenter;
        value.Margin = new Padding(0);
        var cap = new Label
        {
            Text = caption, Font = new Font("Microsoft YaHei UI", 9.5f),
            ForeColor = Muted, Width = 84, TextAlign = ContentAlignment.MiddleCenter,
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
        _matrixBox.Visible = !check;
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

        _matrixBox.Dock = DockStyle.Fill;
        _matrixBox.Multiline = true;
        _matrixBox.ReadOnly = true;
        _matrixBox.ScrollBars = ScrollBars.Vertical;
        _matrixBox.BorderStyle = BorderStyle.None;
        _matrixBox.BackColor = Color.White;
        _matrixBox.ForeColor = Ink;
        _matrixBox.Font = new Font("Microsoft YaHei UI", 10f);
        _matrixBox.Text = MatrixText;
        _matrixBox.Visible = false;
        _contentCard.Controls.Add(_matrixBox);
        return _contentCard;
    }

    private Control BuildLogDrawer()
    {
        _logDrawer.Dock = DockStyle.Fill;
        _logDrawer.Radius = 14;
        _logDrawer.Height = 48;
        _logDrawer.Margin = new Padding(0, 0, 0, 10);
        _logDrawer.Padding = new Padding(18, 6, 14, 6);

        var layout = new TableLayoutPanel
        {
            Dock = DockStyle.Fill, ColumnCount = 1, RowCount = 2, BackColor = Color.White,
        };
        layout.RowStyles.Add(new RowStyle(SizeType.Absolute, 34));
        layout.RowStyles.Add(new RowStyle(SizeType.Percent, 100));

        var head = new TableLayoutPanel
        {
            Dock = DockStyle.Fill, ColumnCount = 3, RowCount = 1, BackColor = Color.White,
        };
        head.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 92));
        head.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
        head.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 76));
        head.Controls.Add(new Label
        {
            Text = "● 运行日志", Font = new Font("Microsoft YaHei UI", 10f, FontStyle.Bold),
            ForeColor = Ink, Dock = DockStyle.Fill, TextAlign = ContentAlignment.MiddleLeft,
        }, 0, 0);
        _logLatest.Font = new Font("Microsoft YaHei UI", 9.5f);
        _logLatest.ForeColor = Muted;
        _logLatest.Dock = DockStyle.Fill;
        _logLatest.TextAlign = ContentAlignment.MiddleLeft;
        _logLatest.AutoEllipsis = true;
        head.Controls.Add(_logLatest, 1, 0);
        _logToggle.Text = "展开 ▾";
        _logToggle.FlatStyle = FlatStyle.Flat;
        _logToggle.FlatAppearance.BorderSize = 0;
        _logToggle.ForeColor = Muted;
        _logToggle.Font = new Font("Microsoft YaHei UI", 10f);
        _logToggle.Dock = DockStyle.Fill;
        _logToggle.Cursor = Cursors.Hand;
        _logToggle.Click += (_, _) => SetLogExpanded(!_logExpanded);
        head.Controls.Add(_logToggle, 2, 0);
        layout.Controls.Add(head, 0, 0);

        _log.Multiline = true;
        _log.ReadOnly = true;
        _log.ScrollBars = ScrollBars.Vertical;
        _log.Dock = DockStyle.Fill;
        _log.Font = new Font("Consolas", 9f);
        _log.BackColor = Color.FromArgb(30, 36, 40);
        _log.ForeColor = Color.Gainsboro;
        _log.BorderStyle = BorderStyle.None;
        _log.Visible = false;
        layout.Controls.Add(_log, 0, 1);

        _logDrawer.Controls.Add(layout);
        return _logDrawer;
    }

    private void SetLogExpanded(bool expanded)
    {
        _logExpanded = expanded;
        _log.Visible = expanded;
        _logDrawer.Height = expanded ? 210 : 48;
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
using var dialog = new UnattendedConfirmDialog(SelectedRoute());
if (dialog.ShowDialog(this)!= DialogResult.OK) return;
SetLogExpanded(true);
await RunScriptAsync(checkOnly: false, unattended: true);
}

private async Task RunScriptAsync(bool checkOnly, bool unattended = false)
{
if (_busy || _runner.IsRunning) return;
SetBusy(true);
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
finally { SetBusy(false);}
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
var unknown = checks.Count(c => c.Status == "Unknown");
_statPass.Text = pass.ToString();
_statBlock.Text = (checks.Count - pass - unknown).ToString();
_statUnknown.Text = unknown.ToString();

var y = 0;
foreach (var c in checks)
{
var (symbol, color, tag) = c.Status switch
{
"Pass" => ("✓", Green, "通过"),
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

private const string MatrixText =
"两套版本矩阵（2026-12-16 核对）\r\n" +
"原版 eNSP 经 tools\\VBox52.dll 等版本锁定的 VirtualBox DLL 调用虚拟机，VirtualBox 6/7 接口已变、原版直接报不支持。" +
"要么留在 5.2，要么用垫片翻译。新版组件不是原版直接支持，不要混装。\r\n\r\n" +
"\r\n" +
" VirtualBox 5.2.44（官方配套 4.2.x–5.2.x，Win10/11 用 5.2.x）\r\n" +
" Wireshark 2.6.6（华为官方配套）\r\n" +
" WinPcap 4.1.3 真版；不装 Npcap（其 WinPcap 兼容模式会冒充并顶掉真 WinPcap）\r\n" +
" 代价：必须关 VBS/Hyper-V，WSL2/Docker/沙盒暂时不能用，可回滚\r\n\r\n" +
"\r\n" +
" VirtualBox 7.2.x（最新稳定 7.2.24，2026-12-15）+ ensp-vbox-shim 垫片\r\n" +
" Wireshark 5.0.0（2026-12-02，自带 Npcap 1.89）；Npcap 1.90（2026-10-21）\r\n" +
" 好处：可保留 WSL2/Hyper-V；代价：第三方二进制补丁、Hyper-V 之上单台 AR 启动 3–5 分钟、未经真机验证\r\n" +
" 手动步骤：装官方 VirtualBox 7.2.x + 原版 eNSP → 只从 github.com/lbxaaa/ensp-vbox-shim Releases 取整合包核对说明" +
" → 备份 eNSP 目录 → 双击其安装.bat → 跑其环境检查.bat → 单台 AR 验证；还原用其卸载.bat\r\n\r\n" +
"\r\n" +
" L1 低风险自动修：Host-Only 网卡创建/IP 设回 192.168.56.1、*_Base 绑定名备份后改、残留进程清理\r\n" +
" L2 需重启：关 VBS/HVCI，先备份、明确告知、重启后自动续跑\r\n" +
" L3 需下载安装：目标版本+官方链接+静默参数，确认后才装；installers\\ 有官方包自动识别\r\n" +
" L4 需手动：BIOS 开虚拟化、幽灵网卡实例清理（逐个确认）、驱动签名；无人值守时跳过并在报告列明\r\n\r\n" +
"免责声明：本工具非华为官方工具，与华为/eNSP 无隶属关系；修改系统设置（关 VBS 等）风险自担，每步均有回滚说明。";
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
"点「开始无人值守修复」后全程不再弹窗，将自动执行：\n\n" +
"• L1 自动修：Host-Only 网卡创建/IP 设回 192.168.56.1、*_Base 绑定名备份后改、残留进程清理\n" +
"• L3 下载安装：缺失/版本不对的组件从官方直链下载并安装（装驱动可能短暂断网）\n" +
"• L2 关 VBS（原版路线需要时）：备份后写入，并自动重启——60 秒倒计时，期间可运行 shutdown /a 取消；" +
"重启会关闭当前所有程序，请先保存工作。重启后 WSL2/Docker/沙盒暂时不能用\n" +
"• 重启登录后自动续跑完成剩余修复并生成报告（GUI 不会自动拉起，完成后重新打开本程序自查确认）\n\n" +
"不会自动做的：L4 需手动项（BIOS 开虚拟化、幽灵网卡实例清理）跳过并在报告中列明，不假装修好。\n\n" +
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
