package dev.apksim.trace;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/**
 * Zero-dependency Perfetto protobuf ({@code .perfetto-trace}) writer.
 *
 * <p>Emits {@code perfetto.protos.Trace} containing {@code TracePacket}s with {@code TrackDescriptor} (process,
 * threads, async tracks, counter tracks), {@code TrackEvent} (slices, instants, counters, debug annotations),
 * {@code PerfSample} (CPU stack samples), and {@code InternedData} (categories, names, frames, callstacks, mappings)
 * using the standard Perfetto wire schema so files open directly in {@code ui.perfetto.dev} and {@code trace_processor}.
 */
final class PerfettoWriter {
  // Wire types
  private static final int WT_VARINT = 0;
  private static final int WT_FIXED64 = 1;
  private static final int WT_LEN = 2;

  // TracePacket fields
  private static final int TP_TIMESTAMP = 8;
  private static final int TP_TRUSTED_PACKET_SEQUENCE_ID = 10;
  private static final int TP_TRACK_EVENT = 11;
  private static final int TP_INTERNED_DATA = 12;
  private static final int TP_SEQUENCE_FLAGS = 13;
  private static final int TP_TRACK_DESCRIPTOR = 60;
  private static final int TP_PERF_SAMPLE = 66;

  // Sequence flags
  private static final int SEQ_INCREMENTAL_STATE_CLEARED = 1;
  private static final int SEQ_NEEDS_INCREMENTAL_STATE = 2;

  // TrackDescriptor fields
  private static final int TD_UUID = 1;
  private static final int TD_NAME = 2;
  private static final int TD_PROCESS = 3;
  private static final int TD_THREAD = 4;
  private static final int TD_PARENT_UUID = 5;
  private static final int TD_COUNTER = 8;

  // ProcessDescriptor fields
  private static final int PD_PID = 1;
  private static final int PD_PROCESS_NAME = 6;

  // ThreadDescriptor fields
  private static final int THD_PID = 1;
  private static final int THD_TID = 2;
  private static final int THD_THREAD_NAME = 5;

  // CounterDescriptor fields
  private static final int CD_IS_INCREMENTAL = 5;

  // TrackEvent fields
  private static final int TE_CATEGORY_IIDS = 3;
  private static final int TE_DEBUG_ANNOTATIONS = 4;
  private static final int TE_TYPE = 9;
  private static final int TE_NAME_IID = 10;
  private static final int TE_TRACK_UUID = 11;
  private static final int TE_COUNTER_VALUE = 30;
  private static final int TE_DOUBLE_COUNTER_VALUE = 44;
  private static final int TE_FLOW_IDS = 47;
  private static final int TE_TERMINATING_FLOW_IDS = 48;

  // TrackEvent.Type
  static final int TYPE_SLICE_BEGIN = 1;
  static final int TYPE_SLICE_END = 2;
  static final int TYPE_INSTANT = 3;
  static final int TYPE_COUNTER = 4;

  // DebugAnnotation fields
  private static final int DA_NAME = 10;
  private static final int DA_BOOL_VALUE = 2;
  private static final int DA_INT_VALUE = 4;
  private static final int DA_DOUBLE_VALUE = 5;
  private static final int DA_STRING_VALUE = 6;

  // PerfSample fields
  private static final int PS_CPU = 1;
  private static final int PS_PID = 2;
  private static final int PS_TID = 3;
  private static final int PS_CALLSTACK_IID = 4;
  private static final int PS_CPU_MODE = 5;
  private static final int PS_MODE_USER = 2;

  // InternedData fields
  private static final int ID_EVENT_CATEGORIES = 1;
  private static final int ID_EVENT_NAMES = 2;
  private static final int ID_FUNCTION_NAMES = 5;
  private static final int ID_FRAMES = 6;
  private static final int ID_CALLSTACKS = 7;
  private static final int ID_MAPPING_PATHS = 17;
  private static final int ID_MAPPINGS = 19;

  private static final int TRUSTED_SEQ_ID = 1;
  private static final long PROCESS_TRACK_UUID = 1L;

  private final int pid;
  private final String processName;
  private final OutputStream out;
  private final Buf scratch = new Buf(512);
  private final Buf packetBuf = new Buf(512);
  private final Buf subBuf = new Buf(256);

  private long nextTrackUuid = 100L;
  private final Map<Long, Long> threadTrackUuids = new HashMap<>();
  private final Map<String, Long> namedTrackUuids = new HashMap<>();
  private final Map<String, Long> counterTrackUuids = new HashMap<>();

  // Intern tables (1-based IDs)
  private final Map<String, Long> categoryIds = new LinkedHashMap<>();
  private final Map<String, Long> nameIds = new LinkedHashMap<>();
  private final Map<String, Long> funcNameIds = new LinkedHashMap<>();
  private final Map<String, Long> mappingPathIds = new LinkedHashMap<>();
  private final Map<String, Long> mappingIds = new LinkedHashMap<>();
  private final Map<String, Long> frameIds = new LinkedHashMap<>();
  private final Map<String, Long> callstackIds = new LinkedHashMap<>();
  private boolean firstInternPacket = true;

  PerfettoWriter(OutputStream out, int pid, String processName) {
    this.out = out;
    this.pid = pid;
    this.processName = processName != null && !processName.isEmpty() ? processName : "apksim";
  }

  void writeAll(List<PerfettoTracer.Event> events, Map<Long, String> threadNames) throws IOException {
    // 1. Process descriptor packet
    writeProcessDescriptor();

    // 2. Pre-emit thread descriptors for all known threads
    for (Map.Entry<Long, String> e : threadNames.entrySet()) {
      ensureThreadTrack(e.getKey(), e.getValue());
    }

    // 3. Emit events in timestamp order
    for (PerfettoTracer.Event ev : events) {
      switch (ev.kind) {
        case PerfettoTracer.KIND_SLICE_BEGIN -> writeTrackEvent(
            ev.timestampNs,
            resolveTrackUuid(ev, threadNames),
            TYPE_SLICE_BEGIN,
            ev.category,
            ev.name,
            0L, 0.0, false, false,
            ev.flowId, ev.terminatingFlowId, ev.args);
        case PerfettoTracer.KIND_SLICE_END -> writeTrackEvent(
            ev.timestampNs,
            resolveTrackUuid(ev, threadNames),
            TYPE_SLICE_END,
            ev.category,
            null,
            0L, 0.0, false, false,
            0L, 0L, null);
        case PerfettoTracer.KIND_INSTANT -> writeTrackEvent(
            ev.timestampNs,
            resolveTrackUuid(ev, threadNames),
            TYPE_INSTANT,
            ev.category,
            ev.name,
            0L, 0.0, false, false,
            ev.flowId, ev.terminatingFlowId, ev.args);
        case PerfettoTracer.KIND_COUNTER_INT -> writeTrackEvent(
            ev.timestampNs,
            ensureCounterTrack(ev.name != null ? ev.name : "counter"),
            TYPE_COUNTER,
            ev.category,
            null,
            ev.longVal, 0.0, true, false,
            0L, 0L, null);
        case PerfettoTracer.KIND_COUNTER_DOUBLE -> writeTrackEvent(
            ev.timestampNs,
            ensureCounterTrack(ev.name != null ? ev.name : "counter"),
            TYPE_COUNTER,
            ev.category,
            null,
            0L, ev.doubleVal, false, true,
            0L, 0L, null);
        case PerfettoTracer.KIND_SAMPLE -> writeSample(ev, threadNames);
      }
    }
    out.flush();
  }

  private long resolveTrackUuid(PerfettoTracer.Event ev, Map<Long, String> threadNames) throws IOException {
    if (ev.trackName != null) {
      return ensureNamedTrack(ev.trackName);
    }
    String tname = threadNames.getOrDefault(ev.tid, "thread-" + ev.tid);
    return ensureThreadTrack(ev.tid, tname);
  }

  private void writeProcessDescriptor() throws IOException {
    Buf pd = subBuf.resetBuf();
    pd.writeVarintField(PD_PID, pid);
    pd.writeStringField(PD_PROCESS_NAME, processName);

    Buf td = scratch.resetBuf();
    td.writeVarintField(TD_UUID, PROCESS_TRACK_UUID);
    td.writeBytesField(TD_PROCESS, pd);

    Buf pkt = packetBuf.resetBuf();
    pkt.writeVarintField(TP_TRUSTED_PACKET_SEQUENCE_ID, TRUSTED_SEQ_ID);
    pkt.writeBytesField(TP_TRACK_DESCRIPTOR, td);
    emitPacket(pkt);
  }

  private long ensureThreadTrack(long tid, String threadName) throws IOException {
    Long existing = threadTrackUuids.get(tid);
    if (existing != null) return existing;
    long uuid = nextTrackUuid++;
    threadTrackUuids.put(tid, uuid);

    Buf thd = subBuf.resetBuf();
    thd.writeVarintField(THD_PID, pid);
    thd.writeVarintField(THD_TID, (int) tid);
    if (threadName != null) thd.writeStringField(THD_THREAD_NAME, threadName);

    Buf td = scratch.resetBuf();
    td.writeVarintField(TD_UUID, uuid);
    td.writeVarintField(TD_PARENT_UUID, PROCESS_TRACK_UUID);
    td.writeBytesField(TD_THREAD, thd);

    Buf pkt = packetBuf.resetBuf();
    pkt.writeVarintField(TP_TRUSTED_PACKET_SEQUENCE_ID, TRUSTED_SEQ_ID);
    pkt.writeBytesField(TP_TRACK_DESCRIPTOR, td);
    emitPacket(pkt);
    return uuid;
  }

  private long ensureNamedTrack(String name) throws IOException {
    Long existing = namedTrackUuids.get(name);
    if (existing != null) return existing;
    long uuid = nextTrackUuid++;
    namedTrackUuids.put(name, uuid);

    Buf td = scratch.resetBuf();
    td.writeVarintField(TD_UUID, uuid);
    td.writeVarintField(TD_PARENT_UUID, PROCESS_TRACK_UUID);
    td.writeStringField(TD_NAME, name);

    Buf pkt = packetBuf.resetBuf();
    pkt.writeVarintField(TP_TRUSTED_PACKET_SEQUENCE_ID, TRUSTED_SEQ_ID);
    pkt.writeBytesField(TP_TRACK_DESCRIPTOR, td);
    emitPacket(pkt);
    return uuid;
  }

  private long ensureCounterTrack(String name) throws IOException {
    Long existing = counterTrackUuids.get(name);
    if (existing != null) return existing;
    long uuid = nextTrackUuid++;
    counterTrackUuids.put(name, uuid);

    Buf cd = subBuf.resetBuf();
    cd.writeVarintField(CD_IS_INCREMENTAL, 0);

    Buf td = scratch.resetBuf();
    td.writeVarintField(TD_UUID, uuid);
    td.writeVarintField(TD_PARENT_UUID, PROCESS_TRACK_UUID);
    td.writeStringField(TD_NAME, name);
    td.writeBytesField(TD_COUNTER, cd);

    Buf pkt = packetBuf.resetBuf();
    pkt.writeVarintField(TP_TRUSTED_PACKET_SEQUENCE_ID, TRUSTED_SEQ_ID);
    pkt.writeBytesField(TP_TRACK_DESCRIPTOR, td);
    emitPacket(pkt);
    return uuid;
  }

  private void writeTrackEvent(
      long timestampNs,
      long trackUuid,
      int type,
      String category,
      String name,
      long longVal,
      double doubleVal,
      boolean hasLong,
      boolean hasDouble,
      long flowId,
      long terminatingFlowId,
      List<PerfettoTracer.Arg> args) throws IOException {
    Buf intern = null;
    long catIid = 0;
    if (category != null && !category.isEmpty()) {
      Long existing = categoryIds.get(category);
      if (existing == null) {
        catIid = categoryIds.size() + 1L;
        categoryIds.put(category, catIid);
        if (intern == null) intern = new Buf(128);
        Buf ec = subBuf.resetBuf();
        ec.writeVarintField(1, catIid);
        ec.writeStringField(2, category);
        intern.writeBytesField(ID_EVENT_CATEGORIES, ec);
      } else {
        catIid = existing;
      }
    }
    long nameIid = 0;
    if (name != null) {
      Long existing = nameIds.get(name);
      if (existing == null) {
        nameIid = nameIds.size() + 1L;
        nameIds.put(name, nameIid);
        if (intern == null) intern = new Buf(128);
        Buf en = subBuf.resetBuf();
        en.writeVarintField(1, nameIid);
        en.writeStringField(2, name);
        intern.writeBytesField(ID_EVENT_NAMES, en);
      } else {
        nameIid = existing;
      }
    }

    Buf te = scratch.resetBuf();
    if (catIid != 0) te.writeVarintField(TE_CATEGORY_IIDS, catIid);
    if (nameIid != 0) te.writeVarintField(TE_NAME_IID, nameIid);
    te.writeVarintField(TE_TYPE, type);
    te.writeVarintField(TE_TRACK_UUID, trackUuid);
    if (hasLong) te.writeVarintField(TE_COUNTER_VALUE, longVal);
    if (hasDouble) te.writeDoubleField(TE_DOUBLE_COUNTER_VALUE, doubleVal);
    if (flowId != 0) te.writeFixed64Field(TE_FLOW_IDS, flowId);
    if (terminatingFlowId != 0) te.writeFixed64Field(TE_TERMINATING_FLOW_IDS, terminatingFlowId);
    if (args != null) {
      for (PerfettoTracer.Arg a : args) {
        Buf da = subBuf.resetBuf();
        da.writeStringField(DA_NAME, a.name);
        switch (a.kind) {
          case PerfettoTracer.Arg.BOOL -> da.writeVarintField(DA_BOOL_VALUE, a.boolVal ? 1 : 0);
          case PerfettoTracer.Arg.INT64 -> da.writeVarintField(DA_INT_VALUE, a.longVal);
          case PerfettoTracer.Arg.DOUBLE -> da.writeDoubleField(DA_DOUBLE_VALUE, a.doubleVal);
          case PerfettoTracer.Arg.STRING -> {
            if (a.strVal != null) da.writeStringField(DA_STRING_VALUE, a.strVal);
          }
        }
        te.writeBytesField(TE_DEBUG_ANNOTATIONS, da);
      }
    }

    Buf pkt = packetBuf.resetBuf();
    pkt.writeVarintField(TP_TIMESTAMP, timestampNs);
    pkt.writeVarintField(TP_TRUSTED_PACKET_SEQUENCE_ID, TRUSTED_SEQ_ID);
    pkt.writeBytesField(TP_TRACK_EVENT, te);
    if (intern != null) {
      pkt.writeBytesField(TP_INTERNED_DATA, intern);
    }
    int flags = SEQ_NEEDS_INCREMENTAL_STATE;
    if (firstInternPacket) {
      flags |= SEQ_INCREMENTAL_STATE_CLEARED;
      firstInternPacket = false;
    }
    pkt.writeVarintField(TP_SEQUENCE_FLAGS, flags);
    emitPacket(pkt);
  }

  private void writeSample(PerfettoTracer.Event ev, Map<Long, String> threadNames) throws IOException {
    StackTraceElement[] stack = ev.stack;
    if (stack == null || stack.length == 0) return;
    ensureThreadTrack(ev.tid, threadNames.getOrDefault(ev.tid, "thread-" + ev.tid));

    Buf intern = null;
    long[] frameIids = new long[stack.length];
    StringBuilder key = new StringBuilder(stack.length * 12);
    // Perfetto Callstack.frame_ids is bottom-of-stack (root) first to top-of-stack (leaf) last.
    for (int i = stack.length - 1, outIdx = 0; i >= 0; i--, outIdx++) {
      StackTraceElement f = stack[i];
      String fnName = f.getClassName() + "." + f.getMethodName();
      String mappingPath = f.getFileName() != null ? f.getFileName() : f.getClassName();
      String frameKey = fnName + ":" + f.getLineNumber();
      Long fid = frameIds.get(frameKey);
      if (fid == null) {
        if (intern == null) intern = new Buf(256);
        long fnIid = internString(funcNameIds, ID_FUNCTION_NAMES, fnName, intern);
        long mapIid = internMapping(mappingPath, intern);
        fid = frameIds.size() + 1L;
        frameIds.put(frameKey, fid);
        Buf fr = subBuf.resetBuf();
        fr.writeVarintField(1, fid);
        fr.writeVarintField(2, fnIid);
        fr.writeVarintField(3, mapIid);
        if (f.getLineNumber() > 0) fr.writeVarintField(4, f.getLineNumber());
        intern.writeBytesField(ID_FRAMES, fr);
      }
      frameIids[outIdx] = fid;
      key.append(fid).append(',');
    }

    String csKey = key.toString();
    Long csIid = callstackIds.get(csKey);
    if (csIid == null) {
      if (intern == null) intern = new Buf(128);
      csIid = callstackIds.size() + 1L;
      callstackIds.put(csKey, csIid);
      Buf cs = subBuf.resetBuf();
      cs.writeVarintField(1, csIid);
      for (long fid : frameIids) cs.writeVarintField(2, fid);
      intern.writeBytesField(ID_CALLSTACKS, cs);
    }

    Buf ps = scratch.resetBuf();
    ps.writeVarintField(PS_CPU, 0);
    ps.writeVarintField(PS_PID, pid);
    ps.writeVarintField(PS_TID, (int) ev.tid);
    ps.writeVarintField(PS_CALLSTACK_IID, csIid);
    ps.writeVarintField(PS_CPU_MODE, PS_MODE_USER);

    Buf pkt = packetBuf.resetBuf();
    pkt.writeVarintField(TP_TIMESTAMP, ev.timestampNs);
    pkt.writeVarintField(TP_TRUSTED_PACKET_SEQUENCE_ID, TRUSTED_SEQ_ID);
    pkt.writeBytesField(TP_PERF_SAMPLE, ps);
    if (intern != null) {
      pkt.writeBytesField(TP_INTERNED_DATA, intern);
    }
    int flags = SEQ_NEEDS_INCREMENTAL_STATE;
    if (firstInternPacket) {
      flags |= SEQ_INCREMENTAL_STATE_CLEARED;
      firstInternPacket = false;
    }
    pkt.writeVarintField(TP_SEQUENCE_FLAGS, flags);
    emitPacket(pkt);
  }

  private long internString(Map<String, Long> table, int fieldNum, String value, Buf intern) {
    Long existing = table.get(value);
    if (existing != null) return existing;
    long iid = table.size() + 1L;
    table.put(value, iid);
    Buf s = subBuf.resetBuf();
    s.writeVarintField(1, iid);
    s.writeStringField(2, value);
    intern.writeBytesField(fieldNum, s);
    return iid;
  }

  private long internMapping(String path, Buf intern) {
    Long existing = mappingIds.get(path);
    if (existing != null) return existing;
    long pathIid = internString(mappingPathIds, ID_MAPPING_PATHS, path, intern);
    long iid = mappingIds.size() + 1L;
    mappingIds.put(path, iid);
    Buf m = subBuf.resetBuf();
    m.writeVarintField(1, iid);
    m.writeVarintField(7, pathIid);
    intern.writeBytesField(ID_MAPPINGS, m);
    return iid;
  }

  private void emitPacket(Buf pkt) throws IOException {
    // Trace.packet = field 1, length-delimited
    writeTag(out, 1, WT_LEN);
    writeVarint(out, pkt.size());
    pkt.writeTo(out);
  }

  private static void writeTag(OutputStream out, int field, int wireType) throws IOException {
    writeVarint(out, ((long) field << 3) | wireType);
  }

  private static void writeVarint(OutputStream out, long v) throws IOException {
    while ((v & ~0x7FL) != 0) {
      out.write((int) ((v & 0x7F) | 0x80));
      v >>>= 7;
    }
    out.write((int) v);
  }

  private static final class Buf extends ByteArrayOutputStream {
    Buf(int cap) {
      super(cap);
    }

    Buf resetBuf() {
      this.count = 0;
      return this;
    }

    @Override
    public synchronized void reset() {
      this.count = 0;
    }

    Buf resetAndReturn() {
      this.count = 0;
      return this;
    }

    void writeTag(int field, int wireType) {
      writeVarint(((long) field << 3) | wireType);
    }

    void writeVarint(long v) {
      while ((v & ~0x7FL) != 0) {
        write((int) ((v & 0x7F) | 0x80));
        v >>>= 7;
      }
      write((int) v);
    }

    void writeVarintField(int field, long v) {
      writeTag(field, WT_VARINT);
      writeVarint(v);
    }

    void writeFixed64Field(int field, long v) {
      writeTag(field, WT_FIXED64);
      for (int i = 0; i < 8; i++) {
        write((int) (v & 0xFF));
        v >>>= 8;
      }
    }

    void writeDoubleField(int field, double v) {
      writeFixed64Field(field, Double.doubleToRawLongBits(v));
    }

    void writeStringField(int field, String s) {
      byte[] b = s.getBytes(StandardCharsets.UTF_8);
      writeTag(field, WT_LEN);
      writeVarint(b.length);
      write(b, 0, b.length);
    }

    void writeBytesField(int field, Buf child) {
      writeTag(field, WT_LEN);
      writeVarint(child.count);
      write(child.buf, 0, child.count);
    }
  }
}
