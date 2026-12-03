r"""原引擎 3D 回放探针控制器（replay 分支验证用）。

用法（游戏进入任意训练关 / 任务后执行）：
    python tools\replay_probe.py scan   # 扫描当前地图已加载哪些潜兵/怪/载具/武器/粒子资源
    python tools\replay_probe.py demo   # 在玩家眼前刷出 3D 潜兵+怪+载具木偶、绕圈跑、发原生曳光弹+跳弹+爆炸+3D音效
    python tools\replay_probe.py cam    # 测试 CameraManager 自由接管镜头平滑移动 3.5 秒并自动恢复
    python tools\replay_probe.py stop   # 一键清除所有木偶并恢复原版镜头
"""
import os
import sys
import time

CONF_DIR = os.path.join(os.environ.get("APPDATA", os.path.expanduser("~")), "Arrowhead", "Helldivers", "hellbox")
CMD_FILE = os.path.join(CONF_DIR, "replay-probe-cmd.txt")
RES_FILE = os.path.join(CONF_DIR, "replay-probe-result.txt")
VALID = ("demo", "cam", "scan", "stop")


def send(cmd, wait_secs=5.0):
    os.makedirs(CONF_DIR, exist_ok=True)
    old_mtime = os.path.getmtime(RES_FILE) if os.path.exists(RES_FILE) else 0.0
    tmp = CMD_FILE + ".tmp"
    with open(tmp, "w", encoding="ascii") as fh:
        fh.write(cmd + "\n")
    os.replace(tmp, CMD_FILE)
    print(f"已发送探针命令: {cmd}，等待游戏内回执...")
    deadline = time.time() + wait_secs
    while time.time() < deadline:
        if os.path.exists(RES_FILE) and os.path.getmtime(RES_FILE) > old_mtime:
            time.sleep(0.08)
            with open(RES_FILE, encoding="utf-8", errors="replace") as fh:
                print("\n" + fh.read().strip())
            return 0
        time.sleep(0.1)
    print("超时未收到回执：请确认游戏已进入关卡（不是飞船/主菜单）且已运行 mod\\build.py install。")
    return 1


def main():
    if len(sys.argv) < 2 or sys.argv[1] not in VALID:
        print("用法: python tools\\replay_probe.py [scan | demo | cam | stop]")
        sys.exit(2)
    sys.exit(send(sys.argv[1]))


if __name__ == "__main__":
    main()
