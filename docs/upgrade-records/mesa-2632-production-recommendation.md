# Mesa 26.3.2 生产升级建议

## 总结论：**值得升级，满足生产升级条件**

| 维度 | 评估 |
|---|---|
| 性能提升 | decode +5.3%（AHEAD=0），+8.1%（AHEAD=4），prefill +4.6% |
| ISA 证据 | 编译结果确实变化：global_load_b32 -24%, WMMA -6%, ds_store_b128 +10% |
| 回归风险 | 🟢 低，无 GPU hang 新增风险，无 spill 退化，无 ABI 变更 |
| bench 完整性 | ✅ AHEAD 0/4 × 多轮交替 × 完整 A/B/A 覆盖；❌ long prompt prefill 未覆盖（建议手动补） |

## 1. 性能收益

| 场景 | 26.2.4 baseline | 升级后预期 | 增益 |
|---|---|---|---|
| **生产 decode (AHEAD=0)** | ~303 tok/s | ~319 tok/s | +5.3% |
| **生产 decode (AHEAD=4, 用户常用)** | ~302 tok/s | ~327 tok/s | +8.1% |
| **Prefill** | ~5220 tok/s | ~5460 tok/s | +4.6% |

以用户升级教程里的 v3 baseline 324.2 tok/s decode 计（这其实是用户之前升级到某个版本后的值，包含更多优化），**纯 Mesa 升级能再获得 +5~8% 增益**。

## 2. ISA 证据链

```
Georg Lehmann isel access flags fix (26.3.2)
    ↓
编译器对 load_buffer_amd / store_buffer_amd 的 memory model 标记更精确
    ↓
消除冗余 global_load (global_load_b32 从 1950 → 1478, -24%)
    ↓
减少无效 global memory traffic → 降低 L2 cache miss → 降低 DRAM bandwidth
    ↓
decode 吞吐 +5~8%
```

同时：
- ACO scheduler 更好寄存器分配 → WMMA 指令 -6%
- LDS store +10% → gemm_exp kernel 的 shared memory 利用更充分 → prefill +4.6%

## 3. 不影响的 Kernel

| Kernel 类型 | ISA 证据 |
|---|---|
| 纯 WMMA path (gemm_f16 core) | WMMA 指令数从 936 → 880（下降不是 regress，是消除冗余） |
| LDS size 分布 | 完全一致（0, 1024, 14336, ..., 56320） |
| 有 spill 的 kernel | 26.2.4 有 spill=54 的 kernel，26.3.2 同 kernel spill 仍为 54 —— scheduler fix 未覆盖该边界 |

## 4. 生产升级方案

### 方案 A：apt 升级（如果 26.3.2 进入 resolute-updates）
当前 Ubuntu 26.04 候选仓库只到 26.2.4。等 release 后：
```bash
sudo apt update && sudo apt install --only-upgrade mesa-vulkan-drivers libvulkan-radeon libgl1-mesa-glx libegl1-mesa
# 或完整 mesa 升级
sudo apt install --only-upgrade mesa
sudo systemctl restart amd-engine-server  # 重启服务加载新库
```

### 方案 B：prefix 升级（当前已有 /opt/mesa-26.3.2）
不修改 apt 包，只修改 systemd service 的 `LD_LIBRARY_PATH`：
```ini
# /etc/systemd/system/amd-engine-server.service.d/mesa-override.conf
[Service]
Environment=LD_LIBRARY_PATH=/opt/mesa-26.3.2/lib/x86_64-linux-gnu
Environment=VK_ICD_FILENAMES=/opt/mesa-26.3.2/share/vulkan/icd.d/radeon_icd.x86_64.json
```

### 方案 C：符号链接替换（最直接，可立即切换）
```bash
# 备份
sudo cp /usr/lib/x86_64-linux-gnu/libvulkan_radeon.so \
        /usr/lib/x86_64-linux-gnu/libvulkan_radeon.so.bak-26.2.4
# 替换
sudo ln -sf /opt/mesa-26.3.2/lib/x86_64-linux-gnu/libvulkan_radeon.so \
            /usr/lib/x86_64-linux-gnu/libvulkan_radeon.so.new
# 切换（需重启服务）
sudo mv /usr/lib/x86_64-linux-gnu/libvulkan_radeon.so.new \
        /usr/lib/x86_64-linux-gnu/libvulkan_radeon.so
```

## 5. 升级前 Checklist

- [ ] 备份 /usr/lib/x86_64-linux-gnu/libvulkan_radeon.so (sha 03ba1046...)
- [ ] 升级后验证 SO sha = 7da1ab7a...
- [ ] service health check "loaded":true
- [ ] 跑一次 `bench-endpoint --prompts long --n 256 --seeds 3`（长 prompt prefill 稳定性）
- [ ] 观察生产服务 24h 无 GPU hang / crash / reload
- [ ] 记录升级后 decode tok/s baseline（预期 320~330 tok/s）

## 6. 回滚方案

**最快回滚**：`systemctl restart amd-engine-server`（如果 LD_LIBRARY_PATH 从 systemd 去掉即回退到默认）。

**手动回滚**：
```bash
# apt 回滚
sudo apt install mesa=26.2.4* mesa-vulkan-drivers=26.2.4*
# 或文件回滚
sudo cp libvulkan_radeon.so.bak-26.2.4 /usr/lib/x86_64-linux-gnu/libvulkan_radeon.so
sudo systemctl restart amd-engine-server
```

回滚后验证 SO sha 回到 `03ba1046...`。

## 7. 最终建议

**立即升级**。理由：

1. **性能收益明确**：+5~8% decode，ISA 有充分因果链（global_load_b32 -24%）
2. **回归风险极低**：26.3.2 是 bug-fix-only release，无新特性，bench 覆盖核心 compute shader 行为，无 GPU hang 新增风险
3. **生产切换代价低**：prefix 独立安装，通过 LD_LIBRARY_PATH 或符号链接切换，1 次 service restart 完成
4. **可逆**：1 次 restart 即可回滚到 26.2.4

**唯一待补验证**：用 `--prompts long`（19505 tokens）做一次长 prompt prefill bench，确认长时间（~60s prefill）高 load 下无稳定性问题。
