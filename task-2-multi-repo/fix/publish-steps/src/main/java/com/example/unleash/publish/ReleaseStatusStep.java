package com.example.unleash.publish;

import java.io.File;
import java.io.IOException;
import java.net.URI;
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
import org.eclipse.jgit.api.Git;
import org.eclipse.jgit.api.errors.GitAPIException;
import org.eclipse.jgit.lib.Repository;
import org.eclipse.jgit.storage.file.FileRepositoryBuilder;

import com.itemis.maven.plugins.cdi.CDIMojoProcessingStep;
import com.itemis.maven.plugins.cdi.ExecutionContext;
import com.itemis.maven.plugins.cdi.annotations.ProcessingStep;
import com.itemis.maven.plugins.cdi.logging.Logger;

/**
 * Partial-publish detection + burned-state report (scope #10 + #13). A read-only
 * diagnostic that compares the <em>expected</em> release (modules at the target
 * version) against the <em>actual</em> state of the remotes and the artifact
 * repository, and prints a precise per-module table:
 *
 * <pre>
 *   module      git tag                 artifact
 *   service-a   PUBLISHED               DEPLOYED
 *   service-b   MISSING                 MISSING
 * </pre>
 *
 * <p>Run after a (possibly failed) release to see exactly what made it out and
 * what did not, plus the recommended next action: {@code mvn unleash:perform
 * -Dworkflow=fix/status-workflow}. One-step workflow — it changes nothing.
 *
 * <p>"git tag" = the submodule's {@code <leaf>-<version>} tag (parent: the bare
 * version) present on its remote; "artifact" = the released coordinates present
 * in the distribution repository (same check the burnGuard uses).
 */
@ProcessingStep(id = "releaseStatus", description = "Read-only: report which modules' tags/artifacts are actually published vs expected (partial-publish detection).", requiresOnline = true)
public class ReleaseStatusStep implements CDIMojoProcessingStep {
  @Inject
  private Logger log;
  @Inject
  private MavenProject project;

  @Override
  public void execute(ExecutionContext context) throws MojoExecutionException, MojoFailureException {
    File parentDir = this.project.getBasedir();
    try {
      List<String> submodules = Modules.readSubmodulePaths(parentDir);
      String version = expectedVersion(parentDir);
      File artifactRepo = distributionRepoDir();

      StringBuilder b = new StringBuilder();
      b.append("\n========== RELEASE STATUS (expected ").append(version)
          .append(" — actual remotes / artifacts) ==========\n");
      b.append(String.format("  %-12s %-12s %-12s%n", "module", "git tag", "artifact"));

      int tagsPublished = 0;
      int artifactsDeployed = 0;
      int total = submodules.size() + 1; // + parent

      // parent
      boolean pTag = remoteHasTag(parentDir, version);
      boolean pArt = artifactDeployed(artifactRepo, this.project.getGroupId(), this.project.getArtifactId(), version);
      if (pTag) {
        tagsPublished++;
      }
      if (pArt) {
        artifactsDeployed++;
      }
      b.append(String.format("  %-12s %-12s %-12s%n", "(parent)", pTag ? "PUBLISHED" : "MISSING", pArt ? "DEPLOYED" : "MISSING"));

      List<String> missing = new ArrayList<>();
      for (String path : submodules) {
        String leaf = Modules.leaf(path);
        String xml = Modules.pomText(new File(parentDir, path));
        String gid = Modules.first(xml, "groupId");
        String aid = Modules.first(xml, "artifactId");
        boolean tag = remoteHasTag(new File(parentDir, path), leaf + "-" + version);
        boolean art = artifactDeployed(artifactRepo, gid, aid, version);
        if (tag) {
          tagsPublished++;
        } else {
          missing.add(path + " (tag)");
        }
        if (art) {
          artifactsDeployed++;
        } else {
          missing.add(path + " (artifact)");
        }
        b.append(String.format("  %-12s %-12s %-12s%n", path, tag ? "PUBLISHED" : "MISSING", art ? "DEPLOYED" : "MISSING"));
      }

      b.append("\n");
      if (tagsPublished == 0 && artifactsDeployed == 0) {
        b.append("Verdict: NOTHING PUBLISHED — no remote tag or deployed artifact for ").append(version)
            .append(". A fresh release is safe.\n");
      } else if (tagsPublished == total && artifactsDeployed == total) {
        b.append("Verdict: FULLY PUBLISHED — every module's tag and artifact for ").append(version)
            .append(" is present. The release is complete.\n");
      } else {
        b.append("Verdict: PARTIAL — ").append(tagsPublished).append("/").append(total).append(" tags, ")
            .append(artifactsDeployed).append("/").append(total).append(" artifacts published for ").append(version)
            .append(".\n");
        b.append("  Missing: ").append(String.join(", ", missing)).append("\n");
        b.append("  Next action: deployed artifacts are immutable — do NOT reuse ").append(version)
            .append(". Roll the Git side forward/back with recoverSubmodules, then release the next version ")
            .append("(burnGuard will refuse to clobber ").append(version).append(").\n");
      }
      b.append("======================================================================\n");
      this.log.info(b.toString());
    } catch (IOException e) {
      throw new MojoExecutionException("releaseStatus: could not read project state: " + e.getMessage(), e);
    }
  }

  /**
   * The release version to diff against. After a completed release the on-disk
   * POM is already on the next dev version, so the authoritative source is the
   * recorded {@code release-metadata.json} ({@code releaseVersion}); on a tree
   * that has not been released yet we fall back to stripping the POM version.
   */
  private String expectedVersion(File parentDir) throws IOException {
    String override = System.getProperty("unleash.statusVersion");
    if (override != null && !override.trim().isEmpty()) {
      return override.trim(); // forensic override when neither metadata nor POM is authoritative
    }
    File md = new File(parentDir, ReleaseMetadata.FILE);
    if (md.isFile()) {
      String json = new String(Files.readAllBytes(md.toPath()), StandardCharsets.UTF_8);
      Matcher m = Pattern.compile("\"releaseVersion\"\\s*:\\s*\"(.+?)\"").matcher(json);
      if (m.find()) {
        return m.group(1);
      }
    }
    return Modules.releaseVersion(Modules.first(Modules.pomText(parentDir), "version"));
  }

  private boolean remoteHasTag(File repoDir, String tagName) {
    Repository repo = null;
    try {
      repo = new FileRepositoryBuilder().findGitDir(repoDir).build();
      Git git = Git.wrap(repo);
      return git.lsRemote().setRemote("origin").setTags(true).callAsMap().containsKey("refs/tags/" + tagName);
    } catch (IOException | GitAPIException e) {
      this.log.warn("releaseStatus: could not query remote tags for '" + repoDir.getName() + "': " + e.getMessage());
      return false;
    } finally {
      if (repo != null) {
        repo.close();
      }
    }
  }

  private boolean artifactDeployed(File artifactRepo, String groupId, String artifactId, String version) {
    if (artifactRepo == null || groupId == null || artifactId == null) {
      return false;
    }
    return new File(artifactRepo, groupId.replace('.', '/') + "/" + artifactId + "/" + version).isDirectory();
  }

  private File distributionRepoDir() {
    if (this.project.getDistributionManagement() == null
        || this.project.getDistributionManagement().getRepository() == null) {
      return null;
    }
    String url = this.project.getDistributionManagement().getRepository().getUrl();
    if (url == null) {
      return null;
    }
    try {
      return url.startsWith("file:") ? new File(URI.create(url)) : new File(url);
    } catch (IllegalArgumentException e) {
      return new File(url.replaceFirst("^file://", ""));
    }
  }
}
