# 32-Bit 5-Stage Pipelined RISC-V Processor Core (SystemVerilog)

<p align="left">
  <img src="https://img.shields.io/badge/HDL-SystemVerilog-1b365d?style=for-the-badge&logo=code" alt="SystemVerilog">
  <img src="https://img.shields.io/badge/ISA-RISC--V%20(RV32I)-darkred?style=for-the-badge&logo=riscv" alt="RISC-V">
  <img src="https://img.shields.io/badge/Architecture-5--Stage%20Pipelined-orange?style=for-the-badge" alt="5-Stage Pipeline">
  <img src="https://img.shields.io/badge/Throughput-1.0%20CPI%20(Hazard--Free)-success?style=for-the-badge" alt="CPI">
  <img src="https://img.shields.io/badge/EDA-ModelSim%20%7C%20Riviera--PRO%20%7C%20Quartus-0071c5?style=for-the-badge&logo=intel" alt="EDA Tools">
</p>

---

## Overview

A synthesizable, 32-bit Harvard-architecture 5-stage pipelined RISC-V (RV32I subset) processor core modeled in **SystemVerilog**. The core implements decoupled pipeline stages (**IF, ID, EX, MEM, WB**) separated by synchronous boundary registers, sustaining a target throughput of **1.0 Clock Cycles Per Instruction (CPI)** on hazard-free sequences.

To eliminate pipeline bubbles and handle data dependencies without software compiler stalls, the architecture integrates:
* **Active Operand Forwarding Unit:** Dynamically detects Read-After-Write (RAW) data hazards across consecutive instructions and steers operand bypass buses directly into the ALU from both `EX/MEM` and `MEM/WB` stages.
* **Hardware Hazard Detection Unit:** Monitors load-use dependencies, automatically freezing the Program Counter (PC) and `IF/ID` register while inserting a single-cycle synchronous flush (bubble) into `ID/EX`.
* **Zero Register Invariant Enforcement:** Dedicated hardware guarantees that writes to register `x0` do not trigger invalid forwarding or corrupt architectural state.

---

## Architectural Lineage & Evolution

> [!NOTE]
> **Evolution from Baseline FPGA Execution Datapath:**  
> This processor core evolved directly from our foundational project: [**S.V_RISCV_32BIT_Datapath_FPGA**](https://github.com/JulioxTito/S.V_RISCV_32BIT_Datapath_FPGA).  
> 
> * **Phase 1 (Baseline Datapath & FPGA Bring-Up):** The initial project focused on designing the core execution datapath (32-entry dual-read register file and ALU), compiling via Intel Quartus Prime Lite, and performing physical board-level silicon bring-up on an **Altera Cyclone IV E FPGA** (Terasic DE2-115) with 7-segment hardware telemetry and switch-driven inputs.
> * **Phase 2 (5-Stage Pipelined Processor Core - This Repo):** This repository expands that verified execution engine into a full-fledged, multi-stage pipelined CPU core. It introduces decoupled fetch, decode, execute, memory, and writeback pipeline boundary registers, dynamic RAW operand forwarding networks, and automated hazard stall logic to sustain maximum instruction throughput.

---

## Microarchitecture & Datapath

The complete microarchitecture is illustrated below, detailing the datapath, pipeline stage boundaries, control signals, and feedback loops:

<p align="center">
  <img src="docs/riscv_5stage_datapath.svg" alt="32-Bit 5-Stage Pipelined RISC-V Datapath Diagram" width="100%">
  <br>
  <em>Figure 1: Full microarchitecture datapath showing IF, ID, EX, MEM, and WB stages with active EX/MEM and MEM/WB operand forwarding paths, hazard stall arbitration, and register writeback loop.</em>
</p>

### Pipeline Stage Breakdown

```mermaid
graph LR
    subgraph IF["1. Fetch (IF)"]
        PC["Program Counter (PC)"] --> IM["Instruction Memory"]
        PC --> ADD4["PC + 4 Adder"]
    end

    subgraph ID["2. Decode (ID)"]
        DEC["Control Decoder"]
        RF["32x32 Reg File (RD1, RD2)"]
        IMM["Immediate Gen"]
        HAZ["Hazard Unit"]
    end

    subgraph EX["3. Execute (EX)"]
        MUXA["Forward MUX A"] --> ALU["32-Bit ALU"]
        MUXB["Forward MUX B"] --> ALUSRC["ALU Src MUX"]
        ALUSRC --> ALU
        FWD["Forwarding Unit"]
    end

    subgraph MEM["4. Memory (MEM)"]
        DM["Data Memory (RAM)"]
    end

    subgraph WB["5. Writeback (WB)"]
        WBMUX["WB MUX (ALU vs Mem)"]
    end

    IM -->|IF/ID Reg| DEC & RF & IMM
    ADD4 -->|IF/ID Reg| ID
    RF -->|ID/EX Reg| MUXA & MUXB
    IMM -->|ID/EX Reg| ALUSRC
    ALU -->|EX/MEM Reg| DM
    ALU -->|EX/MEM Reg Bypass| MEM
    DM -->|MEM/WB Reg| WBMUX
    WBMUX -->|WB Bus / RegWrite| RF
    
    FWD -.->|ForwardA / ForwardB| MUXA & MUXB
    HAZ -.->|Freeze PC & IF/ID| PC
    HAZ -.->|Flush Bubble| EX
```

| Stage | Module | Description & RTL Responsibilities |
| :--- | :--- | :--- |
| **1. IF** | `stage_fetch.sv` | Program counter generation, instruction ROM word addressing, and sequential address increment (`PC + 4`). Freezes on hazard assertion. |
| **2. ID** | `stage_decode.sv` | Instruction field decoding (`rs1`, `rs2`, `rd`), sign extension, and dual-port asynchronous read from the 32-entry register file (`register_file.sv`). |
| **3. EX** | `stage_execute.sv` | Resolves arithmetic/logical operations (`alu.sv`), selects forwarded operands via 3:1 bypass multiplexers (`forward_a`, `forward_b`), and formats store data. |
| **4. MEM** | `stage_memory.sv` | Synchronous data memory bus interface handling read/write requests; routes ALU results through to writeback. |
| **5. WB** | `stage_writeback.sv` | Selects between memory load data and ALU execution results, synchronously committing data to target register `rd` on clock edge. |

---

## Hazard Arbitration & Forwarding Logic

### 1. Data Hazards (Read-After-Write - RAW)

When an instruction in the `EX` stage requires an operand being calculated by an instruction currently in the `MEM` or `WB` stage, the **Forwarding Unit** (`forwarding_unit.sv`) detects the dependency and routes the data directly to the ALU inputs, avoiding pipeline stalls.

**Forwarding Priority Arbitration:**
* **EX Hazard (Priority 1):** If the instruction in `EX/MEM` writes to `rd`, and `rd != 0`, and `rd == ID/EX.rs`:
  $$\text{Forward} = 2'b10 \quad (\text{Select } EX/MEM \text{ result})$$
* **MEM Hazard (Priority 2):** If the instruction in `MEM/WB` writes to `rd`, and `rd != 0`, and `rd == ID/EX.rs`, **AND** the EX hazard condition is not met:
  $$\text{Forward} = 2'b01 \quad (\text{Select } MEM/WB \text{ writeback data})$$
* **No Hazard:** 
  $$\text{Forward} = 2'b00 \quad (\text{Select Register File read operand } rdata)$$

```verilog
// Forward A Selection (stage_execute.sv)
always_comb begin
    case (forward_a)
        2'b10:   op_a = ex_mem_data; // Forwarded from EX/MEM
        2'b01:   op_a = wb_data;     // Forwarded from MEM/WB
        default: op_a = rdata1;      // Register file output
    endcase
end
```

### 2. Load-Use Data Hazards

A load-use hazard occurs when an instruction immediately following a load instruction depends on the loaded memory value. Because memory read data is not available until the end of the `MEM` stage, forwarding alone cannot resolve this in the `EX` stage.

The **Hazard Unit** (`hazard_unit.sv`) identifies this condition and responds in 1 cycle:
```verilog
if (id_ex_mem_read && ((id_ex_rd == if_id_rs1) || (id_ex_rd == if_id_rs2)) && (id_ex_rd != 5'd0)) begin
    pc_write    = 1'b0; // Freeze Program Counter
    if_id_write = 1'b0; // Retain current IF/ID instruction
    id_ex_flush = 1'b1; // Inject bubble (NOP) into ID/EX register
end
```

---

## Verification & Simulation Analysis

The pipelined processor was functionally verified using **Aldec Riviera-PRO**, **ModelSim**, and self-checking SystemVerilog testbenches.

### Waveform Capture

The simulation waveform below illustrates execution through back-to-back dependent arithmetic instructions, highlighting pipeline fill, active bypass multiplexer steering, and in-order register writeback:

<p align="center">
  <img src="sim/waveform_cpu.png" alt="ModelSim / Riviera-PRO Simulation Waveform" width="100%">
  <br>
  <em>Figure 2: Cycle-accurate timing waveform demonstrating PC incrementation, dynamic operand forwarding (`forward_a`, `forward_b`), and register commits at 110 ns, 130 ns, and 150 ns.</em>
</p>

### Cycle-by-Cycle Execution Trace

The test program evaluates three sequential instructions designed with heavy Read-After-Write (RAW) dependencies:

$$\begin{aligned}
\text{Instr 0: } & \texttt{ADD R1, R2, R5} & \longrightarrow & \quad R[1] = 2 + 5 = 7 \\
\text{Instr 1: } & \texttt{SUB R4, R1, R3} & \longrightarrow & \quad R[4] = 7 - 3 = 4 \quad (\text{Requires } R1 \text{ forwarded from Instr 0}) \\
\text{Instr 2: } & \texttt{ADD R6, R4, R1} & \longrightarrow & \quad R[6] = 4 + 7 = 11 \quad (\text{Requires } R4 \text{ from Instr 1 \& } R1 \text{ from Instr 0})
\end{aligned}$$

| Cycle | Time (ns) | IF Stage | ID Stage | EX Stage | MEM Stage | WB Stage | Forwarding Triggered |
| :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| **C1** | $0-20$ | `ADD R1` | *Reset* | *Reset* | *Reset* | *Reset* | - |
| **C2** | $20-40$ | `SUB R4` | `ADD R1` | *Idle* | *Idle* | *Idle* | - |
| **C3** | $40-60$ | `ADD R6` | `SUB R4` | `ADD R1` | *Idle* | *Idle* | - |
| **C4** | $60-80$ | `NOP` | `ADD R6` | `SUB R4` | `ADD R1` | *Idle* | **EX $\rightarrow$ EX:** `forward_a = 2'b10` ($R1=7$) |
| **C5** | $80-100$ | `NOP` | `NOP` | `ADD R6` | `SUB R4` | `ADD R1` | **Dual Bypass:** `forward_a = 2'b10` ($R4=4$), `forward_b = 2'b01` ($R1=7$) |
| **C6** | $100-120$ | `NOP` | `NOP` | `NOP` | `ADD R6` | `SUB R4` | Commit $R[4] = 4$ |
| **C7** | $120-140$ | `NOP` | `NOP` | `NOP` | `NOP` | `ADD R6` | Commit $R[6] = 11$ |

### Automated Self-Checking Testbench Output

```text
==================================================
EDA PLAYGROUND / MODELSIM VERIFICATION COMPLETE
R[1] = 7  (Expected: 7)  --> Verified
R[4] = 4  (Expected: 4)  --> Verified [Forwarded R1 via EX/MEM]
R[6] = 11 (Expected: 11) --> Verified [Dual Forward: R4 via EX/MEM & R1 via MEM/WB]
==================================================
TEST STATUS: PASSED (100% Functional Hazard Resolution)
```

---

## Directory Structure

```text
RISCV_5_Stage_Pipeline/
├── docs/
│   └── riscv_5stage_datapath.svg    # High-resolution vector microarchitecture diagram
├── sim/
│   ├── README.md                    # Detailed verification & hazard timing report
│   └── waveform_cpu.png             # Simulation waveform capture from Aldec Riviera-PRO
├── src/
│   ├── README.md                    # RTL architecture specification & register descriptions
│   ├── alu.sv                       # 32-bit Arithmetic Logic Unit (ADD, SUB)
│   ├── forwarding_unit.sv           # RAW dependency detection & bypass steering logic
│   ├── hazard_unit.sv               # Load-use hazard detection & bubble injection
│   ├── pipe_regs.sv                 # Boundary registers (IF/ID, ID/EX, EX/MEM, MEM/WB)
│   ├── register_file.sv             # 32-entry dual-read, synchronous single-write RF
│   ├── riscv_top.sv                 # Top-level processor core structural wrapper
│   ├── stage_decode.sv              # Instruction decode & operand fetch stage
│   ├── stage_execute.sv             # Execution & ALU operand multiplexing stage
│   ├── stage_fetch.sv               # Instruction fetch & PC generation stage
│   ├── stage_memory.sv              # Memory bus access stage
│   └── stage_writeback.sv           # Result writeback commit stage
└── tb/
    └── top_tb.sv                    # Self-checking pipeline testbench with SVA monitors
```

---

## Getting Started & Simulation

### 1. Running with ModelSim / QuestaSim
```bash
# Create working library
vlib work

# Compile synthesizable RTL and testbench
vlog -sv src/*.sv tb/top_tb.sv

# Invoke simulation in command-line or GUI mode
vsim -c top_tb -do "run -all; quit"
```

### 2. Running with Icarus Verilog
```bash
# Compile with SystemVerilog support
iverilog -g2012 -o riscv_pipeline_sim src/*.sv tb/top_tb.sv

# Run simulation binary and output VCD
vvp riscv_pipeline_sim

# View waveform in GTKWave
gtkwave waveform_pipeline.vcd
```

### 3. FPGA Synthesis (Intel Quartus Prime)
1. Open **Intel Quartus Prime Lite Edition**.
2. Create a new project targeting your FPGA device (e.g., **Cyclone IV EP4CE115F29C7** or **Cyclone V**).
3. Add all files in `src/` to the project and set `riscv_top.sv` as the top-level entity.
4. Run **Analysis & Synthesis**, followed by the **Fitter (Place & Route)** and **TimeQuest Timing Analyzer** to verify setup/hold slack closure.

---

## Author

**Julio Tito**  
*Electrical & Computer Engineering | Rutgers University*  
* **LinkedIn:** [linkedin.com/in/juliotito](http://www.linkedin.com/in/juliotito)  
* **GitHub:** [github.com/JulioxTito](https://github.com/JulioxTito)  
* **Portfolio:** [Engineering Portfolio](https://github.com/JulioxTito)
