# 32 位 ECC 存储控制器

在单端口存储器上实现 SECDED 单错纠正、双错检测、按字节写入、后台巡检和 March C- 内建自检。默认有 256 个字，每个字由 32 位数据和 7 位校验位组成。工程面向 Artix-7 XC7A35T，附 ACX720 V2 和 V3 的独立约束。

## 先做仿真

在 Windows 下用 Vivado 2024.2。从工程根目录启动 PowerShell，若 Vivado 未加入 PATH，使用 `-Vivado` 传入本机 `vivado.bat` 的完整路径。

```powershell
.\run_sim.ps1
Get-ChildItem evidence\*summary.txt | Get-Content
```

脚本会重建 `vivado_project`，执行编解码、控制器、串口、巡检调度和负载对比测试。各测试的摘要和波形写入 `evidence/`。若只需要核心回归，可先用 `scripts/create_project.tcl` 创建工程，再运行 `scripts/verify_all.tcl`。`sim/` 下的测试平台展示了如何注入错误并核对修复结果。

### 仿真回归结果

在 Vivado 2024.2 下运行上述脚本，七组摘要均为 PASS。以下数据来自行为仿真。

| 测试 | 覆盖范围 |
| --- | --- |
| 编解码 | 64 个无错向量、2,496 个单比特错误和 47,424 个双比特错误 |
| 控制器 | 9,912 项检查，含写回、随机读写和自检 |
| UART | 42 个数据包，含校验和错误与非法地址 |
| 两组反馈调度 | 8 个和 11 个定向用例，共 43,395 次周期检查 |
| 两组对比实验 | 每组 8 种负载 × 19 种策略，另有 384 个故障累积用例 |

## 控制器接口

- `rtl/ecc_mem_ctrl.v` 采用单时钟和字地址。请求与响应分别使用 valid/ready 握手。复位后等待 `initialized` 有效。
- `req_op` 的 0、1、2、3 分别表示读并修复、按字节写入、注入异或错误、读取原始码字。`rsp_status[2:0]` 依次表示拒绝操作、不可纠正和已纠正。
- `scrub_mode` 可选择前台优先、轮流执行、等待阈值或进度反馈。`PROGRESS_STYLE=3` 结合剩余工作量和地址组历史调度巡检。

## 板级验证

先确认芯片、板卡版本、时钟和引脚。V3 使用 `.\build_board_v3.ps1`，V2 使用 `.\build_board.ps1`。输出位于 `board_release/`。V3 构建允许 CFGBVS-1 警告，配置电压仍需核对板卡原理图。检查时序和 DRC 后，再按对应开发板手册用 Vivado Hardware Manager 临时下载。仓库不提供预编译位流。

```powershell
python -m pip install -r host/requirements.txt
python host/ecc_console.py --help
```

**复位会清零存储器，MBIST 会覆盖全部测试数据。** 仅在专用实验板上运行验收。下载 style 3 位流并按 S4 复位后，可运行 `.\run_board_check.ps1 -Port COM5`，按实际串口替换 COM5。结果保存在 `board_results/`。

## 许可

原创代码按 [MIT](LICENSE) 发布。Vivado 和器件库需单独安装。
