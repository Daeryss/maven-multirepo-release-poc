package com.example.unleash.publish;

import java.io.File;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.ArrayList;
import java.util.List;

/**
 * Durable record of what the {@link PublishScmStep} is about to push, written
 * into the parent working tree before the first push and deleted once every push
 * succeeds. If the JVM dies mid-publish, the journal survives so the next run's
 * {@link RecoverSubmodulesStep} can roll the publish forward.
 *
 * <p>Format: one line per repo, tab-separated {@code <relPath>\t<branch>\t<sha>}.
 * {@code relPath} is "." for the parent or the submodule path otherwise.
 */
final class PublishJournal {
  static final String FILE_NAME = ".unleash-publish-journal";

  static final class Entry {
    final String relPath; // "." for parent, else submodule path
    final String branch;
    final String sha;

    Entry(String relPath, String branch, String sha) {
      this.relPath = relPath;
      this.branch = branch;
      this.sha = sha;
    }
  }

  private PublishJournal() {
  }

  static File file(File parentDir) {
    return new File(parentDir, FILE_NAME);
  }

  static boolean exists(File parentDir) {
    return file(parentDir).isFile();
  }

  static void write(File parentDir, List<Entry> entries) throws IOException {
    StringBuilder sb = new StringBuilder();
    for (Entry e : entries) {
      sb.append(e.relPath).append('\t').append(e.branch).append('\t').append(e.sha).append('\n');
    }
    Files.write(file(parentDir).toPath(), sb.toString().getBytes(StandardCharsets.UTF_8));
  }

  static List<Entry> read(File parentDir) throws IOException {
    List<Entry> entries = new ArrayList<>();
    for (String line : Files.readAllLines(file(parentDir).toPath(), StandardCharsets.UTF_8)) {
      String[] parts = line.split("\t");
      if (parts.length == 3) {
        entries.add(new Entry(parts[0].trim(), parts[1].trim(), parts[2].trim()));
      }
    }
    return entries;
  }

  static void clear(File parentDir) {
    File f = file(parentDir);
    if (f.isFile()) {
      // best-effort; a stale journal is only consulted by the recovery step,
      // which is idempotent.
      f.delete();
    }
  }
}
