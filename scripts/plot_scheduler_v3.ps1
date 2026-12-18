param([string]$OutputDirectory='')
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Windows.Forms.DataVisualization
$taskRoot=Split-Path $PSScriptRoot -Parent
if(-not $OutputDirectory){$OutputDirectory=Join-Path $taskRoot 'figures'}
$null=New-Item -ItemType Directory -Path $OutputDirectory -Force
$styles=@('reference_','slack_','checkpoint_','guarded_')
$labels=@('原均匀进度','整轮余量','半轮检查点','余量＋分组历史')
$colors=@('#747C87','#4A77AD','#B08046','#21866C')
$data=@{}
foreach($prefix in $styles){
    $rows=@(Import-Csv -LiteralPath (Join-Path $taskRoot ('evidence/'+$prefix+'scrub_benchmark.csv')))
    if($rows.Count -ne 152){throw "Incomplete dataset $prefix"}
    $data[$prefix]=$rows
}
function New-TaskChart([string]$Title,[string]$Sub,[string]$AxisTitle){
    $chart=New-Object System.Windows.Forms.DataVisualization.Charting.Chart
    $chart.Width=1700;$chart.Height=1050;$chart.BackColor=[Drawing.Color]::White;$chart.AntiAliasing='All'
    $area=New-Object System.Windows.Forms.DataVisualization.Charting.ChartArea 'main'
    $area.AxisX.Interval=1;$area.AxisX.MajorGrid.Enabled=$false
    $area.AxisY.Title=$AxisTitle;$area.AxisY.Minimum=0
    foreach($axis in @($area.AxisX,$area.AxisY)){
        $axis.TitleFont=New-Object Drawing.Font('Microsoft YaHei',17)
        $axis.LabelStyle.Font=New-Object Drawing.Font('Microsoft YaHei',15)
        $axis.MajorGrid.LineColor=[Drawing.Color]::FromArgb(225,229,234)
        $axis.LineColor=[Drawing.Color]::Gray
    }
    $chart.ChartAreas.Add($area)
    $t=$chart.Titles.Add($Title);$t.Font=New-Object Drawing.Font('Microsoft YaHei',25)
    $t=$chart.Titles.Add($Sub);$t.Font=New-Object Drawing.Font('Microsoft YaHei',15)
    $t=$chart.Titles.Add('Vivado XSim · 256字 · 每组65536周期 · B=4096、等待保护128 · 相同请求序列')
    $t.Font=New-Object Drawing.Font('Microsoft YaHei',14)
    $t=$chart.Titles.Add('有限合成负载的实测结果；尚未进行实板验证，实测最大值不构成任意负载下的保证。')
    $t.Docking='Bottom';$t.Font=New-Object Drawing.Font('Microsoft YaHei',13)
    return $chart
}

$chart=New-TaskChart '突发请求延迟的迭代结果' '忙512周期、闲1536周期；各版均完成8192笔请求，最大重访均为1792周期' '请求延迟（周期，越低越好）'
try{
    foreach($entry in @(@('平均延迟','mean_completed_latency','#4A77AD'),@('P99延迟','p99_completed_latency','#21866C'))){
        $series=New-Object System.Windows.Forms.DataVisualization.Charting.Series $entry[0]
        $series.ChartType='Column';$series.Color=[Drawing.ColorTranslator]::FromHtml($entry[2])
        $series.Font=New-Object Drawing.Font('Microsoft YaHei',16);$series.IsValueShownAsLabel=$true;$series.LabelFormat='0.00'
        for($i=0;$i -lt 4;$i++){
            $row=$data[$styles[$i]] | Where-Object { [int]$_.load -eq 2 -and [int]$_.case -eq 11 }
            $point=$series.Points.AddXY([double]($i+1),[double]$row.($entry[1]))
            $series.Points[$point].AxisLabel=$labels[$i]
        }
        $chart.Series.Add($series)
    }
    $legend=New-Object System.Windows.Forms.DataVisualization.Charting.Legend
    $legend.Docking='Bottom';$legend.Font=New-Object Drawing.Font('Microsoft YaHei',16);$chart.Legends.Add($legend)
    $chart.SaveImage((Join-Path $OutputDirectory 'v3_burst_latency.png'),'Png')
} finally {$chart.Dispose()}

$chart=New-TaskChart '长忙闲切换时的地址重访间隔' '忙8192周期、闲8192周期；各版均完成8192笔请求' '同址两次巡检完成的最大实测间隔（周期）'
try{
    $series=New-Object System.Windows.Forms.DataVisualization.Charting.Series '实测最大重访'
    $series.ChartType='Column';$series.Font=New-Object Drawing.Font('Microsoft YaHei',17)
    $series.IsValueShownAsLabel=$true;$series.LabelFormat='0'
    for($i=0;$i -lt 4;$i++){
        $row=$data[$styles[$i]] | Where-Object { [int]$_.load -eq 6 -and [int]$_.case -eq 11 }
        $p=$series.Points.AddXY([double]($i+1),[double]$row.max_observed_revisit_cycles)
        $series.Points[$p].AxisLabel=$labels[$i]
        $series.Points[$p].Color=[Drawing.ColorTranslator]::FromHtml($colors[$i])
    }
    $chart.Series.Add($series);$chart.Legends.Clear()
    $t=$chart.Titles.Add('整轮余量与半轮检查点在该指标上变差；最终方案加入跨轮次的地址组历史。')
    $t.Docking='Bottom';$t.Font=New-Object Drawing.Font('Microsoft YaHei',14)
    $chart.SaveImage((Join-Path $OutputDirectory 'v3_long_revisit.png'),'Png')
} finally {$chart.Dispose()}

$names=@('低负载','持续读','短突发','混合饱和','移相突发','较长突发','长忙闲切换','不规则混合')
$chart=New-TaskChart '最终方案在全部八类负载下的P99变化' '相对原均匀进度方案；负值表示延迟降低，正值表示延迟增加' 'P99变化（%，负值为改善）'
try{
    $area=$chart.ChartAreas[0];$area.AxisY.Minimum=-45;$area.AxisY.Maximum=10;$area.AxisY.Interval=10
    $series=New-Object System.Windows.Forms.DataVisualization.Charting.Series '相对变化'
    $series.ChartType='Bar';$series.Font=New-Object Drawing.Font('Microsoft YaHei',15)
    $area.AxisX.IsReversed=$true
    for($load=0;$load -lt 8;$load++){
        $old=$data['reference_'] | Where-Object {[int]$_.load -eq $load -and [int]$_.case -eq 11}
        $new=$data['guarded_'] | Where-Object {[int]$_.load -eq $load -and [int]$_.case -eq 11}
        $delta=100.0*([double]$new.p99_completed_latency/[double]$old.p99_completed_latency-1)
        $p=$series.Points.AddXY([double]($load+1),$delta)
        $series.Points[$p].AxisLabel=$names[$load]
        $series.Points[$p].Color=[Drawing.ColorTranslator]::FromHtml($(if($delta -gt 0){'#BC6545'}else{'#21866C'}))
        $series.Points[$p].Label=('{0:+0.00;-0.00;0.00}%' -f $delta)
    }
    $chart.Series.Add($series);$chart.Legends.Clear()
    $t=$chart.Titles.Add('持续饱和读与混合负载略有退步；P99仅对应窗口内完成请求，须结合未完成数解释。')
    $t.Docking='Bottom';$t.Font=New-Object Drawing.Font('Microsoft YaHei',14)
    $chart.SaveImage((Join-Path $OutputDirectory 'v3_all_loads_p99_change.png'),'Png')
} finally {$chart.Dispose()}
Write-Output 'Created 3 V3 charts from 4 complete measured datasets.'
