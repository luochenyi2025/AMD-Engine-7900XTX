#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""读取本地性能日志 JSON，计算 prefill_tps / decode_tps。"""

import json
import sys


def main(log_path: str) -> None:
    try:
        # 打开并解析 JSON 日志
        with open(log_path, "r", encoding="utf-8") as f:
            log = json.load(f)

        # 提取必需字段
        prefill_time = float(log["prefill_time"])   # Prefill 耗时（秒）
        decode_tokens = float(log["decode_tokens"]) # 解码生成 token 数
        decode_time = float(log["decode_time"])     # 解码耗时（秒）

        # 防止除零
        if prefill_time <= 0 or decode_time <= 0:
            raise ValueError("时间字段必须大于 0")

        # Prefill 的 token 数优先取 prefill_tokens，缺省回退到 decode_tokens
        prefill_tokens = float(log.get("prefill_tokens", decode_tokens))

        # 计算吞吐
        prefill_tps = prefill_tokens / prefill_time
        decode_tps = decode_tokens / decode_time

        # 打印结果
        print(f"prefill_tps: {prefill_tps:.2f} token/s")
        print(f"decode_tps:  {decode_tps:.2f} token/s")
        print(f"prefill_time={prefill_time}s decode_tokens={decode_tokens} decode_time={decode_time}s")

    except FileNotFoundError:
        print(f"[ERROR] 日志文件不存在: {log_path}", file=sys.stderr)
    except json.JSONDecodeError as e:
        print(f"[ERROR] JSON 解析失败: {e}", file=sys.stderr)
    except KeyError as e:
        print(f"[ERROR] 缺少字段: {e}", file=sys.stderr)
    except (ValueError, TypeError) as e:
        print(f"[ERROR] 数据异常: {e}", file=sys.stderr)
    except Exception as e:
        print(f"[ERROR] 未知错误: {e}", file=sys.stderr)


if __name__ == "__main__":
    # 用法: python3 perf_throughput.py perf-log.json
    if len(sys.argv) != 2:
        print("用法: python3 perf_throughput.py <performance_log.json>")
        sys.exit(1)
    main(sys.argv[1])
