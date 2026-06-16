package com.example.unleash.publish;

import java.io.File;
import java.io.IOException;
import java.net.URI;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.ArrayList;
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
 * Burned-version auto-bump (scope #8) — applied as a <em>preflight</em>.
 *
 * <p>Where {@code burnGuard} <em>detects and refuses</em>, this step <em>applies</em>
 * the next safe version: if the current release version is already deployed (burned),
 * it finds the next free version and rewrites every module's POM to
 * {@code <free>-SNAPSHOT} (plus the inter-module dependency refs). Because unleash
 * reads versions from the in-memory reactor model built at JVM start, the bump can
 * only take effect on a <em>fresh</em> invocation — so this runs as a preflight and
 * the {@code release-with-autobump.sh} wrapper chains the bump and the release into
 * one command.
 *
 * <p>Meant to be the only step in {@code fix/autobump-workflow}: it edits (if needed)
 * and ends without releasing. No-op when the current version is free.
 */
@ProcessingStep(id = "burnAutoBump", description = "Preflight: if the release version is burned, rewrite all module POMs to the next free version (auto-bump).", requiresOnline = true)
public class BurnAutoBumpStep implements CDIMojoProcessingStep {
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
      return; // nothing deployed yet — nothing can be burned
    }
    File parentDir = this.project.getBasedir();
    String groupPath = this.project.getGroupId().replace('.', '/');
    String base = stripSnapshot(this.project.getVersion());
    if (base == null) {
      return;
    }
    try {
      List<String> submodules = Modules.readSubmodulePaths(parentDir);
      List<String> artifacts = new ArrayList<>();
      artifacts.add(this.project.getArtifactId());
      for (String sub : submodules) {
        artifacts.add(Modules.leaf(sub));
      }

      if (!isBurned(repoDir, groupPath, artifacts, base)) {
        this.log.info("burnAutoBump: release version " + base + " is free — no bump needed.");
        return;
      }

      String free = base;
      do {
        free = bumpPatch(free);
      } while (isBurned(repoDir, groupPath, artifacts, free));

      // Rewrite every module POM uniformly to <free>-SNAPSHOT + sibling dep refs.
      Map<String, File> dirByLeaf = new LinkedHashMap<>();
      dirByLeaf.put(parentDir.getName(), parentDir);
      for (String sub : submodules) {
        dirByLeaf.put(Modules.leaf(sub), new File(parentDir, sub));
      }
      String freeSnapshot = free + "-SNAPSHOT";
      Map<String, String> artifactIdByLeaf = new LinkedHashMap<>();
      for (Map.Entry<String, File> e : dirByLeaf.entrySet()) {
        artifactIdByLeaf.put(e.getKey(), Modules.first(Modules.pomText(e.getValue()), "artifactId"));
      }
      for (File dir : dirByLeaf.values()) {
        String xml = Modules.setProjectVersion(Modules.pomText(dir), freeSnapshot);
        for (String artifactId : artifactIdByLeaf.values()) {
          xml = Modules.setDependencyVersion(xml, artifactId, freeSnapshot);
        }
        Files.write(new File(dir, "pom.xml").toPath(), xml.getBytes(StandardCharsets.UTF_8));
      }

      this.log.info("burnAutoBump: release version " + base + " is burned — bumped all modules to " + freeSnapshot
          + " (next free is " + free + "). Re-run unleash:perform to release — or use release-with-autobump.sh.");
    } catch (IOException e) {
      throw new MojoExecutionException("burnAutoBump: could not auto-bump the burned version: " + e.getMessage(), e);
    }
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
      return new File(url.replaceFirst("^file://", ""));
    }
  }
}
