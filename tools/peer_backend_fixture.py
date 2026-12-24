"""Start a temporary, loopback-only RakkoDock-Backend for the browser tests."""
import asyncio
import os
import re
from pathlib import Path

DEFAULT_JAR = (Path(__file__).resolve().parents[2] / "RakkoDock-Backend"
               / "target" / "rakkodock-backend.jar")


async def stop_backend(process):
    if process.returncode is None:
        process.terminate()
        try:
            await asyncio.wait_for(process.communicate(), timeout=10)
        except asyncio.TimeoutError:
            process.kill()
            await process.communicate()


async def _startup(process):
    tail = []
    while line := await process.stdout.readline():
        text = line.decode(errors="replace").strip()
        tail = tail[-8:] + [text]
        match = re.search(r"Tomcat started on port (\d+) \(http\)", text)
        if match:
            return "http://127.0.0.1:" + match.group(1)
    raise RuntimeError("Local Spring Boot server exited during startup.\n" + "\n".join(tail))


async def start_backend():
    jar = Path(os.environ.get("RAKKODOCK_BACKEND_JAR", DEFAULT_JAR)).resolve()
    if not jar.is_file():
        raise FileNotFoundError(f"Build {jar} first or set RAKKODOCK_BACKEND_JAR")
    env = os.environ.copy()
    # Same disposable test-only token as tools/peer_fixture.dart.
    env.update(HOST_API_TOKEN="test-publisher-key-with-enough-characters",
               PUBLIC_ORIGIN="", ICE_SERVERS_JSON="[]", TURN_URLS="", TURN_SHARED_SECRET="")
    process = await asyncio.create_subprocess_exec(
        "java", "-jar", str(jar), "--server.address=127.0.0.1", "--server.port=0",
        "--logging.level.org.springframework.boot.tomcat=INFO",
        "--spring.output.ansi.enabled=never", env=env, cwd=jar.parent,
        stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.STDOUT)
    try:
        base = await asyncio.wait_for(_startup(process), timeout=60)
        return process, base
    except BaseException:
        await stop_backend(process)
        raise
