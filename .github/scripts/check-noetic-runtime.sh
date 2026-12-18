#!/usr/bin/env bash
# Run in a clean Noble container after installing only the candidate package.
set -eo pipefail
source /opt/ros/noetic/setup.bash
set -u
export ROS_IP=127.0.0.1 ROS_MASTER_URI=http://127.0.0.1:11311
export ROS_HOME
ROS_HOME="$(mktemp -d)"
master=""
cleanup() {
  if [[ -n "$master" ]]; then
    kill -INT "$master" 2>/dev/null || true
    wait "$master" || true
  fi
  rm -rf -- "$ROS_HOME"
}
trap cleanup EXIT
roscore >"$ROS_HOME/master.log" 2>&1 &
master=$!
for i in {1..30}; do
  if ! kill -0 "$master" 2>/dev/null; then
    cat "$ROS_HOME/master.log" >&2
    exit 1
  fi
  if python3 -c 'import rosgraph; rosgraph.Master("/package_check").getPid()' 2>/dev/null; then
    python3 - <<'PY'
import os
from pathlib import Path
from threading import Event
import rospy
import rosbag
from std_msgs.msg import String
rospy.init_node("package_check")
received = Event()
sub = rospy.Subscriber("/package_check", String, lambda m: m.data == "ready" and received.set())
pub = rospy.Publisher("/package_check", String, queue_size=1, latch=True)
pub.publish("ready")
if not received.wait(10):
    raise SystemExit("Noetic topic round trip timed out")
print("Noetic master and topic round trip passed")

stamp = rospy.Time(17, 345000000)
for compression in (rosbag.Compression.NONE, rosbag.Compression.LZ4):
    path = str(Path(os.environ["ROS_HOME"]) / f"{compression}.bag")
    with rosbag.Bag(path, "w", compression=compression) as bag:
        bag.write("/package_check", String(data="recorded"), t=stamp)
    with rosbag.Bag(path, "r") as bag:
        records = [(topic, message.data, t) for topic, message, t in bag.read_messages()]
    if records != [("/package_check", "recorded", stamp)]:
        raise SystemExit(f"rosbag {compression} round trip failed")
    print(f"rosbag {compression} write and reopen passed")
PY
    exit 0
  fi
  sleep 0.5
done
cat "$ROS_HOME/master.log" >&2
exit 1
