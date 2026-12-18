param([string]$OutputDirectory='')
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Windows.Forms.DataVisualization
$projectRoot=Split-Path $PSScriptRoot -Parent
$dataFile=Join-Path $projectRoot 'evidence/scrub_benchmark.csv'
if(-not (Test-Path -LiteralPath $dataFile)){throw '尚无仿真实测数据，请先运行 run_benchmark.tcl。'}
$allRows=@(Import-Csv -LiteralPath $dataFile)
if($allRows.Count -ne 64){throw "需要完整的 64 组对照数据，实际 $($allRows.Count) 组。"}
if(-not $OutputDirectory){$OutputDirectory=Join-Path $projectRoot 'figures'}
$null=New-Item -ItemType Directory -Path $OutputDirectory -Force
$culture=[Globalization.CultureInfo]::InvariantCulture
$fontName='Microsoft YaHei'
$loads=@('低负载：每 32 周期到达一个读请求','持续高负载：每 4 周期到达一个读请求',
         '突发负载：忙 512 周期、闲 1536 周期','混合访问：50% 读、25% 整字写、25% 字节写')

function Add-PointSeries([object]$Chart,[string]$Name,[object]$Row,[string]$Color,[string]$Marker,[string]$Label,[string]$YField){
    if([int]$Row.paired_visits -le 0){return}
    $series=New-Object System.Windows.Forms.DataVisualization.Charting.Series $Name
    $series.ChartType='Point'
    $series.Color=[Drawing.ColorTranslator]::FromHtml($Color)
    $series.MarkerStyle=$Marker
    $series.MarkerSize=17
    $series.MarkerBorderColor=[Drawing.Color]::White
    $series.MarkerBorderWidth=2
    $series.Font=New-Object Drawing.Font($fontName,14)
    $series.SmartLabelStyle.Enabled=$true
    $series.SmartLabelStyle.MaxMovingDistance=100
    $series.SmartLabelStyle.IsMarkerOverlappingAllowed=$false
    $point=$series.Points.AddXY([double]$Row.max_observed_revisit_cycles,[double]$Row.$YField)
    $series.Points[$point].Label=$Label
    $Chart.Series.Add($series)
}

for($load=0;$load -lt 4;$load++){
    $rows=@($allRows | Where-Object {[int]$_.load -eq $load})
    if($rows.Count -ne 16){throw "负载 $load 的数据不完整。"}
    $metrics=@('completed_per_1000_cycles')
    foreach($metric in $metrics){
    $chart=New-Object System.Windows.Forms.DataVisualization.Charting.Chart
    try{
        $chart.Width=1900
        $chart.Height=1250
        $chart.BackColor=[Drawing.Color]::White
        $chart.AntiAliasing='All'
        $area=New-Object System.Windows.Forms.DataVisualization.Charting.ChartArea 'tradeoff'
        $area.AxisX.Title='同一地址两次巡检完成的最大实测间隔（周期）'
        $area.AxisY.Title='前台吞吐量（每 1000 周期完成请求数）'
        if($metric -eq 'p99_completed_latency'){$area.AxisY.Title='已完成请求的 P99 延迟（含排队，周期）'}
        foreach($axis in @($area.AxisX,$area.AxisY)){
            $axis.TitleFont=New-Object Drawing.Font($fontName,17)
            $axis.LabelStyle.Font=New-Object Drawing.Font($fontName,13)
            $axis.MajorGrid.LineColor=[Drawing.Color]::FromArgb(225,229,234)
            $axis.LineColor=[Drawing.Color]::FromArgb(120,130,140)
            $axis.LabelStyle.Format='0.##'
        }
        $valid=@($rows | Where-Object {[int]$_.paired_visits -gt 0})
        $largestX=($valid | ForEach-Object {[double]$_.max_observed_revisit_cycles} | Measure-Object -Maximum).Maximum
        $largestY=($rows | ForEach-Object {[double]$_.$metric} | Measure-Object -Maximum).Maximum
        $area.AxisX.Minimum=0
        $area.AxisX.Maximum=[Math]::Ceiling($largestX*1.28/100)*100
        $area.AxisY.Minimum=0
        $area.AxisY.Maximum=[Math]::Ceiling($largestY*1.25/5)*5
        $chart.ChartAreas.Add($area)

        $fixed=New-Object System.Windows.Forms.DataVisualization.Charting.Series '固定等待阈值'
        $fixed.ChartType='Line'
        $fixed.Color=[Drawing.ColorTranslator]::FromHtml('#3266A8')
        $fixed.BorderWidth=3
        $fixed.MarkerStyle='Circle'
        $fixed.MarkerSize=11
        $fixed.Font=New-Object Drawing.Font($fontName,13)
        $fixed.SmartLabelStyle.Enabled=$true
        $fixed.SmartLabelStyle.MaxMovingDistance=160
        $fixed.SmartLabelStyle.IsMarkerOverlappingAllowed=$false
        $groups=[ordered]@{}
        foreach($row in @($rows | Where-Object {[int]$_.mode -eq 2} | Sort-Object {[int]$_.limit})){
            if([int]$row.paired_visits -le 0){continue}
            $x=[double]$row.max_observed_revisit_cycles
            $y=[double]$row.$metric
            $key=$x.ToString('R',$culture)+'|'+$y.ToString('R',$culture)
            if(-not $groups.Contains($key)){$groups[$key]=@{X=$x;Y=$y;Limits=@()}}
            $groups[$key].Limits+=([int]$row.limit)
        }
        foreach($entry in $groups.Values){
            $point=$fixed.Points.AddXY([double]$entry.X,[double]$entry.Y)
            $fixed.Points[$point].Label='T='+($entry.Limits -join '/')
        }
        $chart.Series.Add($fixed)

        $foreground=$rows | Where-Object {[int]$_.case -eq 0}
        $alternate=$rows | Where-Object {[int]$_.case -eq 1}
        $progress4096=$rows | Where-Object {[int]$_.case -eq 11}
        $progress8192=$rows | Where-Object {[int]$_.case -eq 12}
        Add-PointSeries $chart '前台优先' $foreground '#72777F' 'Circle' '前台优先' $metric
        Add-PointSeries $chart '前台/巡检交替' $alternate '#D98B19' 'Square' '交替' $metric
        Add-PointSeries $chart '进度反馈 B=4096' $progress4096 '#A94383' 'Triangle' 'B=4096' $metric
        Add-PointSeries $chart '进度反馈 B=8192' $progress8192 '#19876B' 'Diamond' 'B=8192' $metric
        $coordinates=@($rows | ForEach-Object { $_.max_observed_revisit_cycles+'|'+$_.$metric } | Select-Object -Unique)
        if($coordinates.Count -eq 1 -and $valid.Count -eq $rows.Count){
            $chart.Series.Clear()
            $mergedLabel=('全部 16 个策略坐标相同' + "`n" + ('重访 {0} 周期；吞吐 {1:N2}' -f $foreground.max_observed_revisit_cycles,[double]$foreground.completed_per_1000_cycles))
            Add-PointSeries $chart '全部 16 个策略（实测坐标重合）' $foreground '#3266A8' 'Circle' $mergedLabel $metric
        }

        $legend=New-Object System.Windows.Forms.DataVisualization.Charting.Legend
        $legend.Docking='Bottom'
        $legend.Font=New-Object Drawing.Font($fontName,14)
        $legend.Alignment='Center'
        $chart.Legends.Add($legend)
        $title=$chart.Titles.Add('巡检及时性与前台性能的实测取舍')
        if($metric -eq 'p99_completed_latency'){$title.Text='突发负载下的巡检及时性与 P99 延迟'}
        $title.Font=New-Object Drawing.Font($fontName,26)
        $subtitle=$chart.Titles.Add($loads[$load])
        $subtitle.Font=New-Object Drawing.Font($fontName,18)
        $details=$chart.Titles.Add('Vivado XSim · 256 个地址 · 65,536 周期 · 相同到达序列 · 左上方代表更及时且吞吐更高')
        if($metric -eq 'p99_completed_latency'){$details.Text='Vivado XSim · 256 个地址 · 65,536 周期 · 相同到达序列 · 左下方代表更及时且已完成请求的延迟更低'}
        $details.Font=New-Object Drawing.Font($fontName,14)
        $thresholds=$chart.Titles.Add('固定阈值 T=8/12/16/24/32/48/64/96/128；重合点合并标注；进度策略保护阈值均为 128。')
        $thresholds.Docking='Bottom'
        $thresholds.Font=New-Object Drawing.Font($fontName,13)
        $note=$chart.Titles.Add('有限窗口内的实测间隔不构成最坏情况上界。未完成请求、末尾未结束间隔及消融结果在 CSV 中单列。')
        $note.Docking='Bottom'
        $note.Font=New-Object Drawing.Font($fontName,13)
        if($metric -eq 'p99_completed_latency'){
            $censor=$chart.Titles.Add('P99 仅统计测量窗口内已完成请求；解释结果时，需同时查看未完成数量及最老等待时间。')
            $censor.Docking='Bottom'
            $censor.Font=New-Object Drawing.Font($fontName,13)
        }
        if([int]$foreground.paired_visits -le 0){
            $missing=$chart.Titles.Add(('前台优先吞吐量 {0:N2}；未观测到同址两次巡检，因此没有将重访间隔画为 0。' -f [double]$foreground.completed_per_1000_cycles))
            $missing.Docking='Bottom'
            $missing.Font=New-Object Drawing.Font($fontName,13)
        }
        $suffix=''
        if($metric -eq 'p99_completed_latency'){$suffix='_p99'}
        $destination=Join-Path $OutputDirectory ('scrub_tradeoff_load'+$load+$suffix+'.png')
        $chart.SaveImage($destination,'Png')
        Write-Output $destination
    } finally {$chart.Dispose()}
    }
}

# In the burst experiment all measured revisit maxima are equal. A categorical
# P99 bar chart makes the real latency differences legible without data jitter.
$burstRows=@($allRows | Where-Object {[int]$_.load -eq 2 -and [int]$_.case -le 12} | Sort-Object {[int]$_.case})
$bar=New-Object System.Windows.Forms.DataVisualization.Charting.Chart
try{
    $bar.Width=1900;$bar.Height=1400;$bar.BackColor=[Drawing.Color]::White
    $bar.AntiAliasing='All'
    $area=New-Object System.Windows.Forms.DataVisualization.Charting.ChartArea 'burst_latency'
    $area.AxisX.Interval=1
    $area.AxisX.IsReversed=$true
    $area.AxisX.MajorGrid.Enabled=$false
    $area.AxisX.IsLabelAutoFit=$false
    $area.AxisX.LabelStyle.Font=New-Object Drawing.Font($fontName,16)
    $area.AxisY.Title='P99 延迟（含排队，周期；越低越好）'
    $area.AxisY.TitleFont=New-Object Drawing.Font($fontName,18)
    $area.AxisY.LabelStyle.Font=New-Object Drawing.Font($fontName,14)
    $area.AxisY.IsLabelAutoFit=$false
    $area.AxisY.Minimum=0
    $area.AxisY.Maximum=[Math]::Ceiling((($burstRows | ForEach-Object {[double]$_.p99_completed_latency} | Measure-Object -Maximum).Maximum)*1.15/100)*100
    $area.AxisY.MajorGrid.LineColor=[Drawing.Color]::FromArgb(225,229,234)
    $bar.ChartAreas.Add($area)
    $series=New-Object System.Windows.Forms.DataVisualization.Charting.Series 'P99'
    $series.ChartType='Bar'
    $series.IsValueShownAsLabel=$true
    $series.Font=New-Object Drawing.Font($fontName,16)
    $series['BarLabelStyle']='Outside'
    $series['PointWidth']='0.58'
    $index=0
    foreach($row in $burstRows){
        $color='#3266A8'
        switch([int]$row.case){
            0 {$label='前台优先';$color='#72777F'}
            1 {$label='前台/巡检交替';$color='#D98B19'}
            11 {$label='进度反馈 B=4096';$color='#A94383'}
            12 {$label='进度反馈 B=8192';$color='#19876B'}
            default {$label='固定阈值 T='+$row.limit}
        }
        $point=$series.Points.AddXY([double]$index,[double]$row.p99_completed_latency)
        $series.Points[$point].AxisLabel=$label
        $series.Points[$point].Color=[Drawing.ColorTranslator]::FromHtml($color)
        $series.Points[$point].Label=$row.p99_completed_latency
        $index++
    }
    $bar.Series.Add($series)
    $title=$bar.Titles.Add('突发负载：相同巡检及时性下的 P99 延迟')
    $title.Font=New-Object Drawing.Font($fontName,26)
    $revisits=@($burstRows.max_observed_revisit_cycles | Select-Object -Unique)
    $completions=@($burstRows | ForEach-Object {$_.completed+'/'+$_.arrived} | Select-Object -Unique)
    if($revisits.Count -ne 1 -or $completions.Count -ne 1){throw '突发数据已变化：请重新评估同及时性条形图的标题。'}
    $subtitle=$bar.Titles.Add(('所有图示策略实测同址重访最大均为 {0} 周期，完成请求均为 {1}' -f $revisits[0],$completions[0]))
    $subtitle.Font=New-Object Drawing.Font($fontName,18)
    $details=$bar.Titles.Add('忙 512 周期、闲 1536 周期 · 65,536 周期窗口 · 相同到达序列 · 数据来自 Vivado XSim')
    $details.Font=New-Object Drawing.Font($fontName,15)
    $note=$bar.Titles.Add('P99 从请求到达开始计时，包含队列等待；本组请求均在测量窗口内完成。')
    $note.Docking='Bottom';$note.Font=New-Object Drawing.Font($fontName,15)
    $boundary=$bar.Titles.Add('该图描述指定突发负载的实测结果；1792 周期不代表任意流量或背压条件下的保证上界。')
    $boundary.Docking='Bottom';$boundary.Font=New-Object Drawing.Font($fontName,14)
    $destination=Join-Path $OutputDirectory 'scrub_tradeoff_load2_p99.png'
    $bar.SaveImage($destination,'Png')
    Write-Output $destination
} finally {$bar.Dispose()}
