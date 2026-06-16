package com.example.unleash.publish;

import java.io.File;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * Small shared helpers for the read-only steps (plan / validate): reading the
 * submodule list, a few pom.xml fields, the default unleash version transitions,
 * and a topological order of the modules from their inter-module dependencies.
 *
 * <p>Deliberately string/regex based: these steps run <em>before</em> any reactor
 * model is guaranteed and must not mutate or depend on heavyweight Maven wiring.
 * The PoC poms have no {@code <parent>}, so the first {@code <groupId>/<artifactId>}
 * are the project's own.
 */
final class Modules {
  private static final Pattern PATH = Pattern.compile("^\\s*path\\s*=\\s*(.+?)\\s*$");

  private Modules() {
  }

  static String leaf(String path) {
    return new File(path).getName();
  }

  static List<String> readSubmodulePaths(File parentDir) throws IOException {
    List<String> paths = new ArrayList<>();
    File gitmodules = new File(parentDir, ".gitmodules");
    if (!gitmodules.isFile()) {
      return paths;
    }
    for (String line : Files.readAllLines(gitmodules.toPath(), StandardCharsets.UTF_8)) {
      Matcher m = PATH.matcher(line);
      if (m.matches()) {
        paths.add(m.group(1));
      }
    }
    return paths;
  }

  static String pomText(File moduleDir) throws IOException {
    return new String(Files.readAllBytes(new File(moduleDir, "pom.xml").toPath()), StandardCharsets.UTF_8);
  }

  /** First occurrence of {@code <tag>value</tag>} — the project's own for groupId/artifactId/version. */
  static String first(String xml, String tag) {
    Matcher m = Pattern.compile("<" + tag + ">\\s*(.+?)\\s*</" + tag + ">").matcher(xml);
    return m.find() ? m.group(1) : null;
  }

  /** Default unleash release version: strip a trailing {@code -SNAPSHOT}. */
  static String releaseVersion(String current) {
    return current.endsWith("-SNAPSHOT") ? current.substring(0, current.length() - "-SNAPSHOT".length()) : current;
  }

  /** Set the project's own {@code <version>} (the first one in the file — the PoC poms have no parent). */
  static String setProjectVersion(String xml, String newVersion) {
    return xml.replaceFirst("<version>\\s*[^<]+?\\s*</version>", Matcher.quoteReplacement("<version>" + newVersion + "</version>"));
  }

  /** Set the {@code <version>} of a {@code <dependency>} on the given artifactId (artifactId immediately followed by version). */
  static String setDependencyVersion(String xml, String artifactId, String newVersion) {
    Matcher m = Pattern.compile("(<artifactId>\\s*" + Pattern.quote(artifactId) + "\\s*</artifactId>\\s*<version>)\\s*[^<]+?\\s*(</version>)")
        .matcher(xml);
    return m.replaceAll("$1" + Matcher.quoteReplacement(newVersion) + "$2");
  }

  /** Default unleash next dev version: increment the last numeric segment, re-add {@code -SNAPSHOT}. */
  static String nextDevVersion(String releaseVersion) {
    String[] parts = releaseVersion.split("\\.");
    for (int i = parts.length - 1; i >= 0; i--) {
      if (parts[i].matches("\\d+")) {
        parts[i] = Integer.toString(Integer.parseInt(parts[i]) + 1);
        break;
      }
    }
    return String.join(".", parts) + "-SNAPSHOT";
  }

  /**
   * Topological order of the submodules (leaves — depended-upon — first) from
   * inter-module {@code <dependency>} references. Falls back to the input order
   * if a cycle is present (cycles are reported separately by validate).
   */
  static List<String> topoOrder(File parentDir, List<String> paths, Map<String, String> artifactIdByPath)
      throws IOException {
    Set<String> moduleArtifacts = new LinkedHashSet<>(artifactIdByPath.values());
    Map<String, Set<String>> deps = new LinkedHashMap<>(); // path -> sibling artifactIds it depends on
    Map<String, String> pathByArtifact = new LinkedHashMap<>();
    for (Map.Entry<String, String> e : artifactIdByPath.entrySet()) {
      pathByArtifact.put(e.getValue(), e.getKey());
    }
    for (String path : paths) {
      String xml = pomText(new File(parentDir, path));
      Set<String> refs = new LinkedHashSet<>();
      Matcher m = Pattern.compile("<artifactId>\\s*(.+?)\\s*</artifactId>").matcher(xml);
      String own = artifactIdByPath.get(path);
      while (m.find()) {
        String a = m.group(1);
        if (!a.equals(own) && moduleArtifacts.contains(a)) {
          refs.add(a);
        }
      }
      deps.put(path, refs);
    }
    // Kahn: emit a module once all its sibling deps are already emitted.
    List<String> order = new ArrayList<>();
    Set<String> done = new LinkedHashSet<>();
    boolean progress = true;
    while (order.size() < paths.size() && progress) {
      progress = false;
      for (String path : paths) {
        if (done.contains(path)) {
          continue;
        }
        boolean ready = true;
        for (String depArtifact : deps.get(path)) {
          String depPath = pathByArtifact.get(depArtifact);
          if (depPath != null && !done.contains(depPath)) {
            ready = false;
            break;
          }
        }
        if (ready) {
          order.add(path);
          done.add(path);
          progress = true;
        }
      }
    }
    if (order.size() < paths.size()) {
      for (String path : paths) {
        if (!done.contains(path)) {
          order.add(path); // cycle: fall back to input order for the remainder
        }
      }
    }
    return order;
  }

  /** Detect a dependency cycle among the modules (true if one exists). */
  static boolean hasCycle(File parentDir, List<String> paths, Map<String, String> artifactIdByPath)
      throws IOException {
    return topoOrderCount(parentDir, paths, artifactIdByPath) < paths.size();
  }

  private static int topoOrderCount(File parentDir, List<String> paths, Map<String, String> artifactIdByPath)
      throws IOException {
    Set<String> moduleArtifacts = new LinkedHashSet<>(artifactIdByPath.values());
    Map<String, String> pathByArtifact = new LinkedHashMap<>();
    for (Map.Entry<String, String> e : artifactIdByPath.entrySet()) {
      pathByArtifact.put(e.getValue(), e.getKey());
    }
    Map<String, Set<String>> deps = new LinkedHashMap<>();
    for (String path : paths) {
      String xml = pomText(new File(parentDir, path));
      Set<String> refs = new LinkedHashSet<>();
      Matcher m = Pattern.compile("<artifactId>\\s*(.+?)\\s*</artifactId>").matcher(xml);
      String own = artifactIdByPath.get(path);
      while (m.find()) {
        String a = m.group(1);
        if (!a.equals(own) && moduleArtifacts.contains(a)) {
          refs.add(a);
        }
      }
      deps.put(path, refs);
    }
    Set<String> done = new LinkedHashSet<>();
    boolean progress = true;
    while (done.size() < paths.size() && progress) {
      progress = false;
      for (String path : paths) {
        if (done.contains(path)) {
          continue;
        }
        boolean ready = true;
        for (String depArtifact : deps.get(path)) {
          String depPath = pathByArtifact.get(depArtifact);
          if (depPath != null && !done.contains(depPath)) {
            ready = false;
            break;
          }
        }
        if (ready) {
          done.add(path);
          progress = true;
        }
      }
    }
    return done.size();
  }
}
