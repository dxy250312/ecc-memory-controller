$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Windows.Forms.DataVisualization
$root=Split-Path $PSScriptRoot -Parent
$rows=Import-Csv (Join-Path $root 'evidence/arbitration.csv')
$chart=New-Object System.Windows.Forms.DataVisualization.Charting.Chart
$chart.Width=1800
$chart.Height=1000
$chart.BackColor=[System.Drawing.Color]::White
$area=New-Object System.Windows.Forms.DataVisualization.Charting.ChartArea 'counts'
$area.AxisY.Title='操作次数'
$area.AxisY.Minimum=0
$area.AxisY.Maximum=550
$area.AxisY.Interval=100
$area.AxisX.MajorGrid.Enabled=$false
$area.AxisY.MajorGrid.LineColor=[System.Drawing.Color]::LightGray
$area.AxisX.LabelStyle.Font=New-Object System.Drawing.Font('Microsoft YaHei',16)
$area.AxisY.LabelStyle.Font=New-Object System.Drawing.Font('Microsoft YaHei',13)
$area.AxisY.TitleFont=New-Object System.Drawing.Font('Microsoft YaHei',16)
$chart.ChartAreas.Add($area)
$labels=@('前台优先','交替服务','等待阈值')
foreach($pair in @(@('completed','普通读完成数'),@('scrubs','巡检次数'))){
    $series=New-Object System.Windows.Forms.DataVisualization.Charting.Series $pair[1]
    $series.ChartType='Column'
    $series.IsValueShownAsLabel=$true
    $series.Font=New-Object System.Drawing.Font('Microsoft YaHei',15)
    for($idx=0;$idx -lt 3;$idx++){
        $pointIndex=$series.Points.AddXY([double]$idx,[double]$rows[$idx].($pair[0]))
        $series.Points[$pointIndex].AxisLabel=$labels[$idx]
    }
    $chart.Series.Add($series)
}
$legend=New-Object System.Windows.Forms.DataVisualization.Charting.Legend
$legend.Docking='Bottom'
$legend.Font=New-Object System.Drawing.Font('Microsoft YaHei',14)
$chart.Legends.Add($legend)
$title=$chart.Titles.Add('相同访问压力下的巡检仲裁对照')
$title.Font=New-Object System.Drawing.Font('Microsoft YaHei',24)
$subtitle=$chart.Titles.Add('Vivado XSim 实测 · 2000拍 · 连续正常读 · interval=0 · limit=16')
$subtitle.Font=New-Object System.Drawing.Font('Microsoft YaHei',15)
$note=$chart.Titles.Add('前台优先：巡检未获服务，已等待1999拍；交替/阈值：已服务巡检最大等待5/19拍。')
$note.Docking='Bottom'
$note.Font=New-Object System.Drawing.Font('Microsoft YaHei',14)
$null=New-Item -ItemType Directory -Path (Join-Path $root 'figures') -Force
$chart.SaveImage((Join-Path $root 'figures/arbitration_comparison.png'),'Png')
$chart.Dispose()
