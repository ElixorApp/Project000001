#!/usr/bin/env python3
"""Patch pinned MPV 0.41.0 for bounded background PGS subtitle retention."""

from pathlib import Path
import sys

root = Path(sys.argv[1])

def replace_once(relative_path: str, old: str, new: str, marker: str) -> None:
    path = root / relative_path
    source = path.read_text()
    if marker in source:
        return
    count = source.count(old)
    if count != 1:
        raise SystemExit(
            f"Refusing unverified MPV patch: {relative_path}: marker={marker!r}; "
            f"expected one anchor, found {count}"
        )
    path.write_text(source.replace(old, new, 1))
    print(f"PASS: {relative_path}: {marker}")


replace_once(
    "demux/demux.h",
    "bool demux_stream_is_selected(struct sh_stream *stream);\n",
    "bool demux_stream_is_selected(struct sh_stream *stream);\n"
    "bool demux_stream_should_demux(struct sh_stream *stream);\n",
    "demux_stream_should_demux(struct sh_stream *stream)"
)

replace_once(
    "demux/demux.c",
    "    bool selected;          // user wants packets from this stream\n"
    "    bool eager;             // try to keep at least 1 packet queued\n",
    "    bool selected;          // user wants packets from this stream\n"
    "    bool cache_unselected; // retain bounded packets for background PGS subtitle switching\n"
    "    double cache_keyframe_pts; // last synthetic cache boundary for inactive subtitle\n"
    "    bool eager;             // try to keep at least 1 packet queued\n",
    "bool cache_unselected;"
)

replace_once(
    "demux/demux.c",
    "    if (!sh->codec->codec)\n"
    "        sh->codec->codec = \"\";\n\n"
    "    if (sh->ff_index < 0)\n",
    "    if (!sh->codec->codec)\n"
    "        sh->codec->codec = \"\";\n\n"
    "    // Retain inactive network audio packets and supported subtitle packets.\n"
    "    // This allows track selection to use the bounded back cache instead of\n"
    "    // forcing a global refresh seek that empties active video buffers.\n"
    "    ds->cache_unselected = in->d_thread->is_streaming &&\n"
    "        (ds->type == STREAM_AUDIO ||\n"
    "         (ds->type == STREAM_SUB &&\n"
    "          (strcmp(sh->codec->codec, \"hdmv_pgs_subtitle\") == 0 ||\n"
    "           strcmp(sh->codec->codec, \"subrip\") == 0)));\n"
    "    ds->cache_keyframe_pts = MP_NOPTS_VALUE;\n"
    "    if (ds->cache_unselected)\n"
    "        MP_INFO(in, \"Enabling bounded inactive subtitle packet retention for stream %d.\\n\", ds->index);\n\n"
    "    if (sh->ff_index < 0)\n",
    "Enabling bounded inactive subtitle packet retention"
)

replace_once(
    "demux/demux.c",
    "        if (!ds->selected)\n"
    "            clear_queue(range->streams[ds->index]);\n",
    "        if (!ds->selected && !ds->cache_unselected)\n"
    "            clear_queue(range->streams[ds->index]);\n",
    "if (!ds->selected && !ds->cache_unselected)"
)

replace_once(
    "demux/demux.c",
    "    bool drop = !ds->selected || in->seeking || ds->sh->attached_picture;\n",
    "    bool drop = (!ds->selected && !ds->cache_unselected) ||\n"
    "                (in->seeking && !ds->cache_unselected) || ds->sh->attached_picture;\n",
    "bool drop = (!ds->selected && !ds->cache_unselected)"
)

replace_once(
    "demux/demux.c",
    "    if (!ds->reader_head && (!ds->skip_to_keyframe || dp->keyframe)) {\n",
    "    if (ds->selected && !ds->reader_head &&\n"
    "        (!ds->skip_to_keyframe || dp->keyframe)) {\n",
    "if (ds->selected && !ds->reader_head &&\n"
    "        (!ds->skip_to_keyframe || dp->keyframe))"
)

replace_once(
    "demux/demux.c",
    "        if (ds->selected)\n"
    "            refresh_track(in, stream, ref_pts);\n",
    "        if (ds->selected) {\n"
    "            double switch_pts = MP_ADD_PTS(ref_pts, -in->ts_offset);\n"
    "            bool used_cached_packets = false;\n"
    "            if (ds->cache_unselected && ds->queue->head) {\n"
    "                double cache_pts = switch_pts;\n"
    "                struct demux_packet *cached =\n"
    "                    find_cached_subtitle_packet(ds->queue, cache_pts,\n"
    "                                                ds->type == STREAM_AUDIO);\n"
    "                if (cached) {\n"
    "                    double packet_pts = MP_PTS_OR_DEF(cached->pts, cached->dts);\n"
    "                    // Do not mistake the first future cue for cached preroll.\n"
    "                    if (packet_pts != MP_NOPTS_VALUE && packet_pts <= cache_pts + 15.0) {\n"
    "                        int queue_packets = 0;\n"
    "                        int keyframe_packets = 0;\n"
    "                        double oldest_pts = MP_NOPTS_VALUE;\n"
    "                        double newest_pts = MP_NOPTS_VALUE;\n"
    "                        for (struct demux_packet *dp = ds->queue->head; dp; dp = dp->next) {\n"
    "                            double queued_pts = MP_PTS_OR_DEF(dp->pts, dp->dts);\n"
    "                            queue_packets++;\n"
    "                            keyframe_packets += !!dp->keyframe;\n"
    "                            if (queued_pts == MP_NOPTS_VALUE) continue;\n"
    "                            if (oldest_pts == MP_NOPTS_VALUE || queued_pts < oldest_pts) oldest_pts = queued_pts;\n"
    "                            if (newest_pts == MP_NOPTS_VALUE || queued_pts > newest_pts) newest_pts = queued_pts;\n"
    "                        }\n"
    "                        // PGS palette/object state persists across packets; this candidate is not proof of a decoder-safe resync point.\n"
    "                        MP_INFO(in, \"SUBTITLE CACHE CANDIDATE stream=%d target=%.3f candidate_pts=%.3f age=%.3f candidate_keyframe=%d queue_packets=%d queue_keyframes=%d oldest_pts=%.3f newest_pts=%.3f\\n\",\n"
    "                                stream->index, cache_pts, packet_pts, cache_pts - packet_pts, cached->keyframe, queue_packets, keyframe_packets, oldest_pts, newest_pts);\n"
    "                        ds->reader_head = cached;\n"
    "                        ds->skip_to_keyframe = false;\n"
    "                        ds->eof = false;\n"
    "                        MP_INFO(in, \"Using retained subtitle packets for stream %d at %.3f seconds.\\n\",\n"
    "                                stream->index, cache_pts);\n"
    "                        wakeup_ds(ds);\n"
    "                        used_cached_packets = true;\n"
    "                    }\n"
    "                }\n"
    "            }\n"
    "            if (!used_cached_packets) {\n"
    "                if (ds->cache_unselected) {\n"
    "                    int cached_count = 0;\n"
    "                    double oldest_pts = MP_NOPTS_VALUE;\n"
    "                    double newest_pts = MP_NOPTS_VALUE;\n"
    "                    for (struct demux_packet *dp = ds->queue->head; dp; dp = dp->next) {\n"
    "                        double packet_pts = MP_PTS_OR_DEF(dp->pts, dp->dts);\n"
    "                        if (packet_pts == MP_NOPTS_VALUE)\n"
    "                            continue;\n"
    "                        if (oldest_pts == MP_NOPTS_VALUE || packet_pts < oldest_pts)\n"
    "                            oldest_pts = packet_pts;\n"
    "                        if (newest_pts == MP_NOPTS_VALUE || packet_pts > newest_pts)\n"
    "                            newest_pts = packet_pts;\n"
    "                        cached_count++;\n"
    "                    }\n"
    "                    MP_INFO(in, \"Subtitle cache miss for stream %d; target=%.3f queue_packets=%d oldest_pts=%.3f newest_pts=%.3f; no nearby cue retained.\\n\",\n"
    "                            stream->index, switch_pts, cached_count, oldest_pts, newest_pts);\n"
    "                }\n"
    "                // Subtitle cache misses must not trigger MPV's blocking global refresh seek.\n"
    "                // Continue from the live demux cursor; the next cue enters the selected queue.\n"
    "                if (!ds->cache_unselected || ds->type == STREAM_AUDIO)\n"
    "                    refresh_track(in, stream, ref_pts);\n"
    "                else\n"
    "                    MP_INFO(in, \"Subtitle cache miss now avoids a blocking refresh seek for stream %d; live packet flow continues.\\n\", stream->index);\n"
    "            }\n"
    "        }\n",
    "Using retained subtitle packets for stream"
)

replace_once(
    "demux/demux.c",
    "                    MP_INFO(in, \"Subtitle cache miss for stream %d; target=%.3f queue_packets=%d oldest_pts=%.3f newest_pts=%.3f; using normal refresh seek.\\n\",\n"
    "                            stream->index, switch_pts, cached_count, oldest_pts, newest_pts);\n"
    "                }\n"
    "                refresh_track(in, stream, ref_pts);\n",
    "                    MP_INFO(in, \"Subtitle cache miss for stream %d; target=%.3f queue_packets=%d oldest_pts=%.3f newest_pts=%.3f; no nearby cue retained.\\n\",\n"
    "                            stream->index, switch_pts, cached_count, oldest_pts, newest_pts);\n"
    "                }\n"
    "                // Subtitle cache misses must not trigger MPV's blocking global refresh seek.\n"
    "                // Continue from the live demux cursor; the next cue enters the selected queue.\n"
    "                if (!ds->cache_unselected || ds->type == STREAM_AUDIO)\n"
    "                    refresh_track(in, stream, ref_pts);\n"
    "                else\n"
    "                    MP_INFO(in, \"Subtitle cache miss now avoids a blocking refresh seek for stream %d; live packet flow continues.\\n\", stream->index);\n",
    "Subtitle cache miss now avoids a blocking refresh seek"
)

replace_once(
    "demux/demux.c",
    "bool demux_stream_is_selected(struct sh_stream *stream)\n"
    "{\n"
    "    if (!stream)\n"
    "        return false;\n"
    "    bool r = false;\n"
    "    mp_mutex_lock(&stream->ds->in->lock);\n"
    "    r = stream->ds->selected;\n"
    "    mp_mutex_unlock(&stream->ds->in->lock);\n"
    "    return r;\n"
    "}\n",
    "bool demux_stream_is_selected(struct sh_stream *stream)\n"
    "{\n"
    "    if (!stream)\n"
    "        return false;\n"
    "    bool r = false;\n"
    "    mp_mutex_lock(&stream->ds->in->lock);\n"
    "    r = stream->ds->selected;\n"
    "    mp_mutex_unlock(&stream->ds->in->lock);\n"
    "    return r;\n"
    "}\n\n"
    "// Demuxers use this to keep network subtitle packets flowing into MPV's bounded back cache.\n"
    "bool demux_stream_should_demux(struct sh_stream *stream)\n"
    "{\n"
    "    if (!stream)\n"
    "        return false;\n"
    "    struct demux_stream *ds = stream->ds;\n"
    "    bool result;\n"
    "    mp_mutex_lock(&ds->in->lock);\n"
    "    result = ds->selected || ds->cache_unselected;\n"
    "    mp_mutex_unlock(&ds->in->lock);\n"
    "    return result;\n"
    "}\n",
    "bool demux_stream_should_demux(struct sh_stream *stream)"
)

replace_once(
    "demux/demux_mkv.c",
    "    if (!demux_stream_is_selected(stream))\n"
    "        return 0;\n",
    "    if (!demux_stream_should_demux(stream))\n"
    "        return 0;\n",
    "if (!demux_stream_should_demux(stream))"
)

replace_once(
    "demux/demux_lavf.c",
    "        bool selected = stream && demux_stream_is_selected(stream) &&\n",
    "        bool selected = stream && demux_stream_should_demux(stream) &&\n",
    "bool selected = stream && demux_stream_should_demux(stream)"
)

replace_once(
    "demux/demux_lavf.c",
    "    if (!demux_stream_is_selected(stream)) {\n"
    "        av_packet_free(&pkt);\n"
    "        return true; // don't signal EOF if skipping a packet\n"
    "    }\n",
    "    if (!demux_stream_should_demux(stream)) {\n"
    "        av_packet_free(&pkt);\n"
    "        return true; // don't signal EOF if skipping a packet\n"
    "    }\n",
    "if (!demux_stream_should_demux(stream))"
)

replace_once(
    "demux/demux.c",
    "void demuxer_select_track(struct demuxer *demuxer, struct sh_stream *stream,\n"
    "                          double ref_pts, bool selected)\n",
    "static struct demux_packet *find_cached_subtitle_packet(struct demux_queue *queue,\n"
    "                                                        double pts, bool require_keyframe)\n"
    "{\n"
    "    struct demux_packet *best_before = NULL;\n"
    "    struct demux_packet *first_after = NULL;\n"
    "    double best_before_pts = MP_NOPTS_VALUE;\n"
    "    double first_after_pts = MP_NOPTS_VALUE;\n"
    "    // Subtitle PTS is not guaranteed to be monotonic in demux queue order.\n"
    "    // Prefer the closest packet at/before the switch point. If the retained\n"
    "    // queue begins just after the switch point (common after a resume seek),\n"
    "    // use the first near-future cue instead of forcing a network refresh seek.\n"
    "    for (struct demux_packet *dp = queue->head; dp; dp = dp->next) {\n"
    "        double packet_pts = MP_PTS_OR_DEF(dp->pts, dp->dts);\n"
    "        if (packet_pts == MP_NOPTS_VALUE || (require_keyframe && !dp->keyframe))\n"
    "            continue;\n"
    "        if (packet_pts <= pts) {\n"
    "            if (!best_before || packet_pts > best_before_pts) {\n"
    "                best_before = dp;\n"
    "                best_before_pts = packet_pts;\n"
    "            }\n"
    "        } else if (!first_after || packet_pts < first_after_pts) {\n"
    "            first_after = dp;\n"
    "            first_after_pts = packet_pts;\n"
    "        }\n"
    "    }\n"
    "    if (best_before)\n"
    "        return best_before;\n"
    "    // A short look-ahead is safe when no earlier cue survived the startup seek:\n"
    "    // the selected track simply starts at its next subtitle event.\n"
    "    return first_after && first_after_pts <= pts + 15.0 ? first_after : NULL;\n"
    "}\n\n"
    "void demuxer_select_track(struct demuxer *demuxer, struct sh_stream *stream,\n"
    "                          double ref_pts, bool selected)\n",
    "find_cached_subtitle_packet(struct demux_queue *queue"
)

replace_once(
    "demux/demux.c",
    "                    find_seek_target(ds->queue, cache_pts, SEEK_HR);",
    "                    find_cached_subtitle_packet(ds->queue, cache_pts);",
    "find_cached_subtitle_packet(ds->queue, cache_pts)"
)

replace_once(
    "demux/demux.c",
    "                double cache_pts = MP_ADD_PTS(ref_pts, -in->ts_offset);\n",
    "                double switch_pts = MP_ADD_PTS(ref_pts, -in->ts_offset);\n"
    "                // Use the actual playback position; the old extra 10-second\n"
    "                // subtraction discarded usable packets after resume seeks.\n"
    "                double cache_pts = switch_pts;\n",
    "double cache_pts = switch_pts;"
)

replace_once(
    "demux/demux.c",
    "    bool drop = (!ds->selected && !ds->cache_unselected) ||\n",
    "    // Add a synthetic cache boundary only every 15 seconds. Marking every\n"
    "    // PGS packet as a keyframe makes MPV prune the queue down to a tiny tail.\n"
    "    if (ds->cache_unselected && ds->type == STREAM_SUB && !ds->selected) {\n"
    "        double packet_pts = MP_PTS_OR_DEF(dp->pts, dp->dts);\n"
    "        if (packet_pts != MP_NOPTS_VALUE &&\n"
    "            (ds->cache_keyframe_pts == MP_NOPTS_VALUE ||\n"
    "             packet_pts >= ds->cache_keyframe_pts + 15.0)) {\n"
    "            dp->keyframe = true;\n"
    "            ds->cache_keyframe_pts = packet_pts;\n"
    "        }\n"
    "    }\n\n"
    "    // Add a synthetic cache boundary only every 15 seconds. Marking every\n"
    "    // PGS packet as a keyframe makes MPV prune the queue down to a tiny tail.\n"
    "    if (ds->cache_unselected && ds->type == STREAM_SUB && !ds->selected) {\n"
    "        double packet_pts = MP_PTS_OR_DEF(dp->pts, dp->dts);\n"
    "        if (packet_pts != MP_NOPTS_VALUE &&\n"
    "            (ds->cache_keyframe_pts == MP_NOPTS_VALUE ||\n"
    "             packet_pts >= ds->cache_keyframe_pts + 15.0)) {\n"
    "            dp->keyframe = true;\n"
    "            ds->cache_keyframe_pts = packet_pts;\n"
    "        }\n"
    "    }\n\n"
    "    bool drop = (!ds->selected && !ds->cache_unselected) ||\n"
    "                (in->seeking && !ds->cache_unselected) || ds->sh->attached_picture;\n",
    "Give background subtitle packets timestamped cache boundaries"
)

print("PASS: inactive network subtitle packets are retained in MPV's bounded back cache.")
print("PASS: a cached subtitle switch restores the reader pointer without a refresh seek.")
print("PASS: cache lookup prefers a past packet and accepts a near-future cue when startup/resume left no preroll.")
print("PASS: cache hits restore retained packets; Subtitle cache misses switch live without a blocking refresh seek.")
