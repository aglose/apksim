# Build from the repository root with docker/playground/build.sh.
FROM ghcr.io/aglose/apksim:0.95.0@sha256:8d0d98a68872c701c9cbe233d13b0d5b1657e87a780410548930fbb7e2b1e6b1
ENV HOME=/work MALLOC_ARENA_MAX=2 APKSIM_APK_AOT_AUTO=0
RUN chown 10001 /work /opt/apksim/work /opt/apksim/work/cache /opt/apksim/work/tmp
COPY sample.apk websockets.whl /work/
USER 10001:10001
# Pretranslate this exact APK once. Never ship the test launch's app data.
RUN python3 -m zipfile -e websockets.whl /work && \
    apksim --headless --exit-after-first-frame --device 400x760@1.5 --network-profile offline /work/sample.apk && \
    rm -rf /opt/apksim/work/cache/data && \
    echo '/work/sample.apk ComposeApp -- --device 400x760@1.5 --max-fps 30 --network-profile offline' > /work/apps.txt
COPY gateway.py /work/
ENTRYPOINT ["tini", "--", "python3", "-Bu", "/work/gateway.py"]
