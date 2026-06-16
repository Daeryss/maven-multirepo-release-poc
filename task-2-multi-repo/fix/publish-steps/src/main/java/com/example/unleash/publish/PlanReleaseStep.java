package com.example.unleash.publish;

import java.io.File;
import java.io.IOException;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

import javax.inject.Inject;

import org.apache.maven.plugin.MojoExecutionException;
import org.apache.maven.plugin.MojoFailureException;
import org.apache.maven.project.MavenProject;

import com.itemis.maven.plugins.cdi.CDIMojoProcessingStep;
import com.itemis.maven.plugins.cdi.ExecutionContext;
import com.itemis.maven.plugins.cdi.annotations.ProcessingStep;
import com.itemis.maven.plugins.cdi.logging.Logger;

/**
 * Dry-run / plan mode (scope #20): print exactly what a release would do —
 * release version, each module's current → release → next-dev versions, the
 * parent and submodule tag names, the artifact coordinates and the publish
 * order — and make <em>no</em> changes.
 *
 * <p>It is meant to be the only step in a one-step workflow
 * ({@code fix/plan-workflow}), so the run prints the plan and ends with BUILD
 * SUCCESS having touched nothing (no commits, tags, pushes, or deploys). Run:
 * {@code mvn unleash:perform -Dworkflow=fix/plan-workflow}.
 *
 * <p>Versions follow unleash's default policy (strip {@code -SNAPSHOT} for the
 * release, bump the last numeric segment for the next dev version); the publish
 * order is the modules' topological order (depended-upon first), then the parent.
 */
@ProcessingStep(id = "planRelease", description = "Dry-run: print the release plan (versions, tags, artifacts, order) without making any change.", requiresOnline = false)
public class PlanReleaseStep implements CDIMojoProcessingStep {
  @Inject
  private Logger log;
  @Inject
  private MavenProject project;

  @Override
  public void execute(ExecutionContext context) throws MojoExecutionException, MojoFailureException {
    File parentDir = this.project.getBasedir();
    try {
      List<String> submodules = Modules.readSubmodulePaths(parentDir);

      // Gather per-module coordinates + versions.
      Map<String, String> artifactIdByPath = new LinkedHashMap<>();
      Map<String, String> gidByPath = new LinkedHashMap<>();
      Map<String, String> curByPath = new LinkedHashMap<>();
      for (String path : submodules) {
        String xml = Modules.pomText(new File(parentDir, path));
        artifactIdByPath.put(path, Modules.first(xml, "artifactId"));
        gidByPath.put(path, Modules.first(xml, "groupId"));
        curByPath.put(path, Modules.first(xml, "version"));
      }

      String parentPom = Modules.pomText(parentDir);
      String parentCurrent = Modules.first(parentPom, "version");
      String releaseVersion = Modules.releaseVersion(parentCurrent);
      String nextDev = Modules.nextDevVersion(releaseVersion);
      List<String> order = Modules.topoOrder(parentDir, submodules, artifactIdByPath);

      StringBuilder b = new StringBuilder();
      b.append("\n========== RELEASE PLAN (dry-run — no changes made) ==========\n");
      b.append("Release version : ").append(releaseVersion).append("\n");
      b.append("Next dev version: ").append(nextDev).append("\n");
      b.append("Parent tag      : ").append(releaseVersion).append("\n\n");
      b.append("Modules (release order — depended-upon first):\n");
      int i = 1;
      for (String path : order) {
        String rel = Modules.releaseVersion(curByPath.get(path));
        b.append(String.format("  %d. %-12s %s -> %s -> %s%n", i++, path,
            curByPath.get(path), rel, Modules.nextDevVersion(rel)));
        b.append("       tag      : ").append(Modules.leaf(path)).append("-").append(rel).append("\n");
        b.append("       artifact : ").append(gidByPath.get(path)).append(":")
            .append(artifactIdByPath.get(path)).append(":").append(rel).append("\n");
      }
      b.append("\nPublish order   : ");
      for (String path : order) {
        b.append(path).append(" -> ");
      }
      b.append("parent\n");
      b.append("==============================================================\n");
      this.log.info(b.toString());
      this.log.info("planRelease: dry-run complete — no commits, tags, pushes or deploys were made.");
    } catch (IOException e) {
      throw new MojoExecutionException("planRelease: could not build the plan: " + e.getMessage(), e);
    }
  }
}
