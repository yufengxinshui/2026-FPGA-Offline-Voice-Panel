# PC 授时脚本：通过板载 UART 每 10s 发送一次当前时间
# 用法：powershell -ExecutionPolicy Bypass -File sync_time.ps1 -Port COM3
# 说明：
#   1. 串口参数固定 9600 8N1，与 uart_rx.v 一致
#   2. 帧格式 "T" + HHMMSS + 换行；FPGA 收到后写入 PCF8563
#   3. 开发板设置页打开时，串口授时被门控，不打断手动校时
param(
    [string]$Port = "COM3",
    [int]$IntervalSec = 10
)

$sp = New-Object System.IO.Ports.SerialPort $Port, 9600, [System.IO.Ports.Parity]::None, 8, [System.IO.Ports.StopBits]::One
$sp.NewLine = "`n"
$sp.Open()
Write-Host "sync_time: $Port @9600, every $IntervalSec s. Ctrl+C to stop."

try {
    while ($true) {
        $frame = "T" + (Get-Date).ToString("HHmmss") + "`n"
        $sp.Write($frame)
        Write-Host ("sent: " + $frame.Trim())
        Start-Sleep -Seconds $IntervalSec
    }
} finally {
    $sp.Close()
}
