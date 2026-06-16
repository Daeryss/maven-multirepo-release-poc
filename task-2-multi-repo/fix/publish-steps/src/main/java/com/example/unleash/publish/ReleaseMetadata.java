package com.example.unleash.publish;

import java.io.File;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.ArrayList;
import java.util.List;

/**
 * Machine-readable model of what a multi-repo release produced (scope #5):
 * the release version, the parent repo, and one entry per submodule capturing
 * branch, HEAD, the released commit, the tag, the artifact coordinates and
 * whether the publish phase completed.
 *
 * <p>This is the substrate the operator-facing report (#22), the burned-state
 * report (#13) and partial-publish detection (#10) build on. It is serialized
 * to {@code release-metadata.json} at the parent by {@link RecordReleaseMetadataStep};
 * JSON is hand-written so the steps jar pulls in no extra dependency.
 */
public class ReleaseMetadata {
  public static final String FILE = "release-metadata.json";

  public String releaseVersion;
  public Repo parent;
  public final List<Repo> modules = new ArrayList<>();

  /** One repository's released state (parent or a submodule). */
  public static class Repo {
    public String repo;          // relative path: "." for the parent, else e.g. "service-a"
    public String branch;        // branch the release landed on
    public String headSha;       // current branch HEAD
    public String releaseCommit; // commit the release tag points at (may differ from HEAD after the dev-version commit)
    public String tag;           // tag name in this repo ("1.0.0" for parent, "service-a-1.0.0" for a submodule)
    public String artifact;      // released coordinates groupId:artifactId:version (null for a pom-only parent if unknown)
    public boolean published;    // whether the publish phase completed for this repo

    Repo(String repo) {
      this.repo = repo;
    }
  }

  public static void write(File parentDir, ReleaseMetadata m) throws IOException {
    Files.write(new File(parentDir, FILE).toPath(), m.toJson().getBytes(StandardCharsets.UTF_8));
  }

  public String toJson() {
    StringBuilder b = new StringBuilder();
    b.append("{\n");
    b.append("  \"releaseVersion\": ").append(str(this.releaseVersion)).append(",\n");
    b.append("  \"parent\": ").append(repoJson(this.parent, "  ")).append(",\n");
    b.append("  \"modules\": [");
    for (int i = 0; i < this.modules.size(); i++) {
      b.append(i == 0 ? "\n" : ",\n").append("    ").append(repoJson(this.modules.get(i), "    "));
    }
    b.append(this.modules.isEmpty() ? "]\n" : "\n  ]\n");
    b.append("}\n");
    return b.toString();
  }

  private static String repoJson(Repo r, String indent) {
    if (r == null) {
      return "null";
    }
    String in = indent + "  ";
    return "{\n"
        + in + "\"repo\": " + str(r.repo) + ",\n"
        + in + "\"branch\": " + str(r.branch) + ",\n"
        + in + "\"headSha\": " + str(r.headSha) + ",\n"
        + in + "\"releaseCommit\": " + str(r.releaseCommit) + ",\n"
        + in + "\"tag\": " + str(r.tag) + ",\n"
        + in + "\"artifact\": " + str(r.artifact) + ",\n"
        + in + "\"published\": " + r.published + "\n"
        + indent + "}";
  }

  private static String str(String s) {
    if (s == null) {
      return "null";
    }
    StringBuilder b = new StringBuilder("\"");
    for (int i = 0; i < s.length(); i++) {
      char c = s.charAt(i);
      switch (c) {
        case '"':  b.append("\\\""); break;
        case '\\': b.append("\\\\"); break;
        case '\n': b.append("\\n");  break;
        case '\r': b.append("\\r");  break;
        case '\t': b.append("\\t");  break;
        default:   b.append(c);
      }
    }
    return b.append("\"").toString();
  }
}
