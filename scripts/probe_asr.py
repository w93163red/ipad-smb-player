#!/usr/bin/env python3
"""POST a WAV file to an OpenAI-compatible audio transcription endpoint.

Usage: python3 scripts/probe_asr.py ENDPOINT MODEL WAV
"""

import argparse
import json
from pathlib import Path
import time
import uuid
import urllib.request


def multipart_body(model: str, wav: bytes) -> tuple[bytes, str]:
    boundary = f"----probe-asr-{uuid.uuid4().hex}"
    body = bytearray()

    def field(name: str, value: str) -> None:
        body.extend(
            (
                f'--{boundary}\r\nContent-Disposition: form-data; name="{name}"\r\n\r\n'
                f"{value}\r\n"
            ).encode()
        )

    field("model", model)
    field("response_format", "json")
    body.extend(
        (
            f'--{boundary}\r\nContent-Disposition: form-data; name="file"; '
            f'filename="audio.wav"\r\nContent-Type: audio/wav\r\n\r\n'
        ).encode()
    )
    body.extend(wav)
    body.extend(f"\r\n--{boundary}--\r\n".encode())
    return bytes(body), boundary


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Transcribe one WAV and print its text and request latency.",
        usage="python3 scripts/probe_asr.py ENDPOINT MODEL WAV",
    )
    parser.add_argument("endpoint", metavar="ENDPOINT", help="full /v1/audio/transcriptions URL")
    parser.add_argument("model", metavar="MODEL", help="server-side model name, for example cohere")
    parser.add_argument("wav", metavar="WAV", type=Path, help="WAV file to upload as audio.wav")
    args = parser.parse_args()

    body, boundary = multipart_body(args.model, args.wav.read_bytes())
    request = urllib.request.Request(
        args.endpoint,
        data=body,
        headers={"Content-Type": f"multipart/form-data; boundary={boundary}"},
        method="POST",
    )
    started = time.monotonic()
    with urllib.request.urlopen(request, timeout=60) as response:
        payload = json.loads(response.read().decode("utf-8"))
    elapsed_ms = (time.monotonic() - started) * 1000

    text = payload.get("text")
    if not isinstance(text, str):
        raise SystemExit("response JSON does not contain a string 'text' field")
    print(text)
    print(f"elapsed_ms={elapsed_ms:.1f}")


if __name__ == "__main__":
    main()
