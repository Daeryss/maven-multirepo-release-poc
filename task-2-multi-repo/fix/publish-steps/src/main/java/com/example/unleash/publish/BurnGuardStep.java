package com.example.unleash.publish;

import java.io.File;
import java.io.IOException;
import java.net.URI;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.ArrayList;
import java.util.List;

import javax.inject.Inject;

import org.apache.maven.plugin.MojoExecutionException;
import org.apache.maven.plugin.MojoFailureException;
import org.apache.maven.project.MavenProject;

import com.itemis.maven.plugins.cdi.CDIMojoProcessingStep;
import com.itemis.maven.plugins.cdi.ExecutionContext;
import com.itemis.maven.plugins.cdi.annotations.ProcessingStep;
import com.itemis.maven.plugins.cdi.logging.Logger;

/**
 * Version "burning" (Feature 6).
 *
 * <p>If a previous release deployed some artifacts and then failed, those versions
 * are immutable and must never be reused. unleash's own checks do <em>not</em>
 * prevent this — an empirical test showed a retry happily re-releasing (clobbering)
 * the burned version. This preflight step closes that hole: before any release
 * work, it asks the distribution repository whether the about-to-be-released
 * version of any module is already deployed and, if so, **fails fast** with the
 * next free version to use — so a burned version is never silently clobbered.
 *
 * <p>Ordered before {@code setReleaseVersions}. No-op when nothing is burned, so
 * normal releases are unaffected. Relies on the default "strip -SNAPSHOT" version
 * strategy and a uniform version across modules (true for this PoC).
 *
 * <p>It guards rather than auto-bumps inside the same release JVM on purpose:
 * editing the POM files here would not change the versions unleash uses — Maven
 * has already built the reactor model from the on-disk POMs before any step runs
 * (verified empirically). {@link BurnAutoBumpStep} provides auto-bump as a
 * separate preflight followed by a fresh {@code unleash:perform} invocation.
 */
@ProcessingStep(id = "burnGuard", description = "Version burning: fail fast if the target release version is already deployed, reporting the next free version.", requiresOnline = true)
public class BurnGuardStep implements CDIMojoProcessingStep {
  @Inject
  private Logger log;
  @Inject
  private MavenProject project;

  @Override
  public void execute(ExecutionContext context) throws MojoExecutionException, MojoFailureException {
    if (this.project.getDistributionManagement() == null
        || this.project.getDistributionManagement().getRepository() == null) {
      return;
    }
    File repoDir = repoDir(this.project.getDistributionManagement().getRepository().getUrl());
    if (repoDir == null || !repoDir.isDirectory()) {
      return; // nothing deployed yet
    }
    File parentDir = this.project.getBasedir();
    String groupPath = this.project.getGroupId().replace('.', '/');
    String base = stripSnapshot(this.project.getVersion());
    if (base == null) {
      return;
    }

    List<String> artifacts = new ArrayList<>();
    artifacts.add(this.project.getArtifactId());           // the aggregator
    artifacts.addAll(readSubmodulePaths(parentDir));        // submodule paths == artifactIds here

    if (!isBurned(repoDir, groupPath, artifacts, base)) {
      return; // target version is free — normal release
    }

    String free = base;
    do {
      free = bumpPatch(free);
    } while (isBurned(repoDir, groupPath, artifacts, free));

    throw new MojoExecutionException("burnGuard: release version " + base
        + " is already deployed (burned) — refusing to clobber it. Bump the module versions to "
        + free + "-SNAPSHOT and re-run unleash:perform.");
  }

  private boolean isBurned(File repoDir, String groupPath, List<String> artifacts, String version) {
    for (String artifact : artifacts) {
      if (new File(repoDir, groupPath + "/" + artifact + "/" + version).isDirectory()) {
        return true;
      }
    }
    return false;
  }

  private static String stripSnapshot(String v) {
    return (v != null && v.endsWith("-SNAPSHOT")) ? v.substring(0, v.length() - "-SNAPSHOT".length()) : null;
  }

  private static String bumpPatch(String v) {
    int dot = v.lastIndexOf('.');
    int patch = Integer.parseInt(v.substring(dot + 1));
    return v.substring(0, dot + 1) + (patch + 1);
  }

  private File repoDir(String url) {
    if (url == null) {
      return null;
    }
    try {
      return url.startsWith("file:") ? new File(URI.create(url)) : new File(url);
    } catch (IllegalArgumentException e) {
      // some file:// URLs with ${...} already interpolated but not URI-legal; fall back
      return new File(url.replaceFirst("^file://", ""));
    }
  }

  private List<String> readSubmodulePaths(File parentDir) throws MojoExecutionException {
    List<String> paths = new ArrayList<>();
    File gitmodules = new File(parentDir, ".gitmodules");
    if (!gitmodules.isFile()) {
      return paths;
    }
    try {
      for (String line : Files.readAllLines(gitmodules.toPath(), StandardCharsets.UTF_8)) {
        String t = line.trim();
        if (t.startsWith("path")) {
          int eq = t.indexOf('=');
          if (eq > 0) {
            paths.add(t.substring(eq + 1).trim());
          }
        }
      }
    } catch (IOException e) {
      throw new MojoExecutionException("burnGuard: could not read .gitmodules: " + e.getMessage(), e);
    }
    return paths;
  }
}
