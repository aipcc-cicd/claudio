"""Pass through Pi JSONL, but don't report a failed or incomplete turn as success."""
import json
import signal
import subprocess
import sys


def main():
    done = failed = False
    completed = False
    with subprocess.Popen(sys.argv[1:], stdout=subprocess.PIPE) as pi:
        for sig in (signal.SIGINT, signal.SIGTERM):
            signal.signal(sig, lambda signum, frame: pi.send_signal(signum))
        try:
            for line in pi.stdout:
                sys.stdout.buffer.write(line)
                sys.stdout.buffer.flush()
                event = json.loads(line)
                if event["type"] == "message_end":
                    message = event["message"]
                    if message["role"] == "assistant":
                        completed = message.get("stopReason") == "stop"
                        failed |= message.get("stopReason") in {"error", "aborted", "length"}
                elif event["type"] == "agent_end":
                    done = True
        except BaseException:
            pi.terminate()
            raise
        code = pi.wait()
    if code:
        return code if code > 0 else 128 - code
    if failed or not done or not completed:
        print("Claudio: Pi turn failed or incomplete", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
