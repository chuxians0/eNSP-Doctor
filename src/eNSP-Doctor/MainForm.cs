using System.Diagnostics;
using System.Security.Principal;

namespace EnspDoctor;

internal sealed class MainForm: Form
{
private readonly ScriptRunner _runner = new();
private readonly Label _tierBadge = new();
private readonly Label _routeHint = new();
private readonly ComboBox _routeBox = new();
private readonly DataGridView _grid = new();
private readonly TextBox _log = new();
private readonly Button _btnCheck = new();
private readonly Button _btnFix = new();
private readonly Button _btnReport = new();
private readonly Button _btnLogs = new();
private string? _lastReportHtml;

public MainForm()
{
Text = $"eNSP 自查自修复 v{ScriptHost.Version}";
Width = 1020;
Height = 740;
MinimumSize = new Size(860, 600);
StartPosition = FormStartPosition.CenterScreen;
Font = new Font("Microsoft YaHei UI", 9.5f);
AutoScaleMode = AutoScaleMode.Dpi;
try { Icon = Icon.ExtractAssociatedIcon(Application.ExecutablePath);} catch {}

BuildLayout();
WireRunner();
Load += (_, _) => OnLoadInit();
}

private void BuildLayout()
{
var root = new TableLayoutPanel
{
Dock = DockStyle.Fill,
RowCount = 3,
ColumnCount = 1,
Padding = new Padding(10),
};
root.RowStyles.Add(new RowStyle(SizeType.Absolute, 64));
root.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
root.RowStyles.Add(new RowStyle(SizeType.Absolute, 48));
Controls.Add(root);

// ---- 顶部结论区 ----
var top = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 3, RowCount = 1};
top.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 55));
top.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 25));
top.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 20));

_tierBadge.Text = "尚未自查";
_tierBadge.Font = new Font("Microsoft YaHei UI", 16f, FontStyle.Bold);
_tierBadge.ForeColor = Color.Gray;
_tierBadge.Dock = DockStyle.Fill;
_tierBadge.TextAlign = ContentAlignment.MiddleLeft;
top.Controls.Add(_tierBadge, 0, 0);

var routePanel = new FlowLayoutPanel { Dock = DockStyle.Fill, FlowDirection = FlowDirection.TopDown};
routePanel.Controls.Add(new Label { Text = "路线（默认按已装 VirtualBox 判定）", AutoSize = true});
_routeBox.DropDownStyle = ComboBoxStyle.DropDownList;
_routeBox.Width = 220;
_routeBox.Items.AddRange(new object[]
{
"自动判定",
"原版路线：VirtualBox 5.2.44 组合",
"新版垫片路线：VirtualBox 7.2.x（只说明）",
});
_routeBox.SelectedIndex = 0;
_routeBox.SelectedIndexChanged += (_, _) => UpdateRouteHint();
routePanel.Controls.Add(_routeBox);
top.Controls.Add(routePanel, 1, 0);

_routeHint.Dock = DockStyle.Fill;
_routeHint.ForeColor = Color.DimGray;
top.Controls.Add(_routeHint, 2, 0);
root.Controls.Add(top, 0, 0);
UpdateRouteHint();

// ---- 中部：状态表 / 版本矩阵 页签 ----
var tabs = new TabControl { Dock = DockStyle.Fill};
var pageCheck = new TabPage("自查结果");
var split = new SplitContainer
{
Dock = DockStyle.Fill,
Orientation = Orientation.Horizontal,
SplitterDistance = 300,
};
SetupGrid();
split.Panel1.Controls.Add(_grid);
_log.Multiline = true;
_log.ReadOnly = true;
_log.ScrollBars = ScrollBars.Vertical;
_log.Dock = DockStyle.Fill;
_log.Font = new Font("Consolas", 9f);
_log.BackColor = Color.FromArgb(30, 30, 30);
_log.ForeColor = Color.Gainsboro;
split.Panel2.Controls.Add(_log);
pageCheck.Controls.Add(split);
tabs.TabPages.Add(pageCheck);

var pageMatrix = new TabPage("版本矩阵与路线说明");
pageMatrix.Controls.Add(new TextBox
{
Dock = DockStyle.Fill,
Multiline = true,
ReadOnly = true,
ScrollBars = ScrollBars.Vertical,
Font = new Font("Microsoft YaHei UI", 10f),
Text = MatrixText,
});
tabs.TabPages.Add(pageMatrix);
root.Controls.Add(tabs, 0, 1);

// ---- 底部按钮 ----
var bottom = new FlowLayoutPanel { Dock = DockStyle.Fill, FlowDirection = FlowDirection.LeftToRight};
SetupButton(_btnCheck, "开始自查", async (_, _) => await RunScriptAsync(checkOnly: true));
SetupButton(_btnFix, "一键修复", async (_, _) => await RunScriptAsync(checkOnly: false));
SetupButton(_btnReport, "查看报告", (_, _) => OpenReport());
SetupButton(_btnLogs, "打开日志目录", (_, _) => OpenFolder(Path.Combine(ScriptHost.ScriptsDir, "logs")));
_btnReport.Enabled = false;
bottom.Controls.AddRange(new Control[] { _btnCheck, _btnFix, _btnReport, _btnLogs});
root.Controls.Add(bottom, 0, 2);
}

private void SetupButton(Button b, string text, EventHandler onClick)
{
b.Text = text;
b.Width = 130;
b.Height = 36;
b.Margin = new Padding(0, 4, 10, 4);
b.Click += onClick;
}

private void SetupGrid()
{
_grid.Dock = DockStyle.Fill;
_grid.ReadOnly = true;
_grid.AllowUserToAddRows = false;
_grid.AllowUserToDeleteRows = false;
_grid.RowHeadersVisible = false;
_grid.SelectionMode = DataGridViewSelectionMode.FullRowSelect;
_grid.AutoSizeRowsMode = DataGridViewAutoSizeRowsMode.AllCells;
_grid.DefaultCellStyle.WrapMode = DataGridViewTriState.True;
_grid.Columns.Add("status", "状态");
_grid.Columns.Add("level", "分级");
_grid.Columns.Add("name", "项目");
_grid.Columns.Add("evidence", "证据");
_grid.Columns.Add("action", "办法");
_grid.Columns[0].Width = 90;
_grid.Columns[1].Width = 55;
_grid.Columns[2].Width = 150;
_grid.Columns[3].FillWeight = 55;
_grid.Columns[4].FillWeight = 45;
_grid.Columns[3].AutoSizeMode = DataGridViewAutoSizeColumnMode.Fill;
_grid.Columns[4].AutoSizeMode = DataGridViewAutoSizeColumnMode.Fill;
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
AppendLog("点「开始自查」先看逐项状态；「一键修复」按 L1→L3→L2→L4 分级，每步弹窗确认。");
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

private string SelectedRoute() => _routeBox.SelectedIndex switch
{
1 => "Original",
2 => "Shim",
_ => "Auto",
};

private void UpdateRouteHint()
{
_routeHint.Text = _routeBox.SelectedIndex switch
{
1 => "原版：5.2.44+2.6.6+WinPcap，需关 VBS",
2 => "垫片：7.2.x+新组件，可保留 WSL2；垫片只说明不自动装",
_ => "按已装 VirtualBox 版本自动判定路线",
};
}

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
FillGrid(checks);
}
catch (Exception ex) { AppendLog($"报告解析失败：{ex.Message}");}
});
_runner.WaitReboot += () => BeginInvoke(() =>
MessageBox.Show(
"检测到待重启状态：关 VBS 已写入但还没重启。\n必须整机重启才生效，重启登录后程序会自动续跑。\n重启前反复试 AR 没用（还没生效）。",
"需要重启", MessageBoxButtons.OK, MessageBoxIcon.Warning));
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
$"影响：{req.Impact}\n\n" +
$"回滚：{req.Rollback}\n\n" +
"选「是」：60 秒后重启（可在 60 秒内运行 shutdown /a 取消），重启登录后自动续跑自查+剩余修复。\n" +
"选「否」：稍后手动重启，状态与续跑项已保留，下次运行自动续。";
result = MessageBox.Show(text, "必须重启", MessageBoxButtons.YesNo,
MessageBoxIcon.Warning) == DialogResult.Yes;
});
return result;
};
}

private async Task RunScriptAsync(bool checkOnly)
{
if (_runner.IsRunning) return;
SetBusy(true);
AppendLog(checkOnly? "==== 开始自查 ====": "==== 开始一键修复（分级确认）====");
try
{
var exit = await _runner.RunAsync(checkOnly, SelectedRoute());
AppendLog($"==== 结束，退出码 {exit}（0=一档 1=二档可修复 2=三档阻断较多 10=需重启续跑）====");
if (!checkOnly && exit == 0)
AppendLog("最后一步（必须人工确认）：开 eNSP 只启动一台 AR2220，能进 <Huawei> 命令行，再拖一台交换机互联 ping 通，才算修好。");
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
_btnCheck.Enabled =!busy;
_btnFix.Enabled =!busy;
_routeBox.Enabled =!busy;
UseWaitCursor = busy;
}

private void SetTier(int tier)
{
(_tierBadge.Text, _tierBadge.ForeColor) = tier switch
{
1 => ("结论：一档 可直接用", Color.FromArgb(22, 140, 60)),
2 => ("结论：二档 可修复后用", Color.FromArgb(200, 130, 0)),
3 => ("结论：三档 阻断较多", Color.FromArgb(190, 40, 40)),
_ => ("尚未自查", Color.Gray),
};
}

private void FillGrid(List<CheckItem> checks)
{
_grid.Rows.Clear();
foreach (var c in checks)
{
var i = _grid.Rows.Add(c.StatusText, c.Level, c.Name, c.Evidence, c.Action);
var color = c.Status switch
{
"Pass" => Color.FromArgb(220, 245, 225),
"AutoFix" => Color.FromArgb(220, 235, 255),
"NeedRestart" => Color.FromArgb(255, 238, 210),
"NeedInstall" => Color.FromArgb(238, 225, 255),
"Manual" => Color.FromArgb(255, 222, 222),
_ => Color.FromArgb(235, 235, 235),
};
_grid.Rows[i].DefaultCellStyle.BackColor = color;
}
}

private void AppendLog(string line)
{
_log.AppendText(line + Environment.NewLine);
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
" L4 需手动：BIOS 开虚拟化、幽灵网卡实例清理（逐个确认）、驱动签名\r\n\r\n" +
"免责声明：本工具非华为官方工具，与华为/eNSP 无隶属关系；修改系统设置（关 VBS 等）风险自担，每步均有回滚说明。";
}
