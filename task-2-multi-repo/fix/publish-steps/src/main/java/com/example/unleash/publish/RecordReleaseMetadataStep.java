package com.example.unleash.publish;

import java.io.File;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.ArrayList;
import java.util.List;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

import javax.inject.Inject;

import org.apache.maven.plugin.MojoExecutionException;
import org.apache.maven.plugin.MojoFailureException;
import org.apache.maven.project.MavenProject;
import org.eclipse.jgit.lib.ObjectId;
import org.eclipse.jgit.lib.Repository;
import org.eclipse.jgit.revwalk.RevWalk;
import org.eclipse.jgit.storage.file.FileRepositoryBuilder;
import org.eclipse.jgit.treewalk.TreeWalk;

import com.itemis.maven.plugins.cdi.CDIMojoProcessingStep;
import com.itemis.maven.plugins.cdi.ExecutionContext;
import com.itemis.maven.plugins.cdi.annotations.ProcessingStep;
import com.itemis.maven.plugins.cdi.logging.Logger;

/**
 * Records a machine-readable {@link ReleaseMetadata} document at the end of a
 * release (scope #5): release version, parent repo, and one entry per submodule
 * with branch / HEAD / released commit / tag / artifact coordinates / published
 * flag. Written to {@code release-metadata.json} at the parent.
 *
 * <p>Placed last (after {@code publishScm}) so every commit, tag and push has
 * happened and the recorded state is the final one. Best-effort and never fails
 * the release: a release that succeeded should not be reported as failed just
 * because the metadata file could not be written — any problem is logged.
 *
 * <p>The released version is taken from this run's own submodule tags
 * ({@code <leaf>-<version>}), which are authoritative because the fork created
 * them; the artifact coordinates are read from each released {@code pom.xml}
 * blob at its tag, so they reflect the released version, not the on-disk
 * next-SNAPSHOT.
 */
@ProcessingStep(id = "recordReleaseMetadata", description = "Writes a machine-readable release-metadata.json (modules, versions, commits, tags, artifacts).", requiresOnline = false)
public class RecordReleaseMetadataStep implements CDIMojoProcessingStep {
  private static final Pattern PATH = Pattern.compile("^\\s*path\\s*=\\s*(.+?)\\s*$");

  @Inject
  private Logger log;
  @Inject
  private MavenProject project;

  @Override
  public void execute(ExecutionContext context) throws MojoExecutionException, MojoFailureException {
    File parentDir = this.project.getBasedir();
    try {
      List<String> submodules = readSubmodulePaths(parentDir);
      String version = discoverReleaseVersion(parentDir, submodules);
      if (version == null) {
        this.log.info("recordReleaseMetadata: no release tag found; skipping (nothing to record).");
        return;
      }

      ReleaseMetadata md = new ReleaseMetadata();
      md.releaseVersion = version;
      md.parent = describe(parentDir, ".", version, version); // parent tag is the bare version
      for (String sub : submodules) {
        String leaf = new File(sub).getName();
        md.modules.add(describe(new File(parentDir, sub), sub, leaf + "-" + version, version));
      }

      ReleaseMetadata.write(parentDir, md);
      ReleaseMetadata.writeReport(parentDir, md);
      this.log.info("recordReleaseMetadata: wrote " + ReleaseMetadata.FILE + " + " + ReleaseMetadata.REPORT
          + " for " + version + " (" + md.modules.size() + " module(s)).");
    } catch (IOException e) {
      // Best-effort: a successful release must not be reported as failed here.
      this.log.warn("recordReleaseMetadata: could not write release metadata: " + e.getMessage());
    }
  }

  /** Build one Repo entry from a repository's released state. */
  private ReleaseMetadata.Repo describe(File repoDir, String relPath, String tagName, String version) {
    ReleaseMetadata.Repo r = new ReleaseMetadata.Repo(relPath);
    Repository repo = null;
    try {
      repo = new FileRepositoryBuilder().findGitDir(repoDir).build();
      r.branch = repo.getBranch();
      ObjectId head = repo.resolve("HEAD");
      r.headSha = head != null ? head.getName() : null;
      ObjectId tagCommit = repo.resolve(tagName + "^{commit}");
      if (tagCommit != null) {
        r.tag = tagName;
        r.releaseCommit = tagCommit.getName();
        r.artifact = artifactAtTag(repo, tagCommit, version);
      }
      r.published = true; // recorded after publishScm completed
    } catch (IOException e) {
      this.log.warn("recordReleaseMetadata: could not read '" + relPath + "': " + e.getMessage());
    } finally {
      if (repo != null) {
        repo.close();
      }
    }
    return r;
  }

  /** Read groupId:artifactId from the pom.xml blob at the released commit; version is the release version. */
  private String artifactAtTag(Repository repo, ObjectId commitId, String version) {
    try (RevWalk walk = new RevWalk(repo);
        TreeWalk tw = TreeWalk.forPath(repo, "pom.xml", walk.parseCommit(commitId).getTree())) {
      if (tw == null) {
        return null;
      }
      String pom = new String(repo.open(tw.getObjectId(0)).getBytes(), StandardCharsets.UTF_8);
      String gid = first(pom, "groupId");
      String aid = first(pom, "artifactId");
      if (gid == null || aid == null) {
        return null;
      }
      return gid + ":" + aid + ":" + version;
    } catch (IOException e) {
      return null;
    }
  }

  // The PoC poms have no <parent>, so the first groupId/artifactId are the project's own.
  private static String first(String xml, String tag) {
    Matcher m = Pattern.compile("<" + tag + ">\\s*(.+?)\\s*</" + tag + ">").matcher(xml);
    return m.find() ? m.group(1) : null;
  }

  /** The release version is the suffix of any of this run's "<leaf>-<version>" submodule tags. */
  private String discoverReleaseVersion(File parentDir, List<String> submodules) {
    for (String sub : submodules) {
      String leaf = new File(sub).getName();
      Repository repo = null;
      try {
        repo = new FileRepositoryBuilder().findGitDir(new File(parentDir, sub)).build();
        for (String ref : repo.getTags().keySet()) {
          if (ref.startsWith(leaf + "-")) {
            return ref.substring(leaf.length() + 1);
          }
        }
      } catch (IOException e) {
        // try the next submodule
      } finally {
        if (repo != null) {
          repo.close();
        }
      }
    }
    return null;
  }

  private List<String> readSubmodulePaths(File parentDir) throws IOException {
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
}
