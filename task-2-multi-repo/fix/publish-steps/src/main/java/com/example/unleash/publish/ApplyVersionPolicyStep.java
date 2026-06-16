package com.example.unleash.publish;

import java.io.File;
import java.io.IOException;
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
 * Per-module version policy (scope #19) — applied as a <em>preflight</em>.
 *
 * <p>unleash computes each module's release version from {@code project.getVersion()}
 * of the in-memory reactor model, which Maven builds from the on-disk POMs at JVM
 * start (see {@code CalculateVersions}). So a step cannot change the released
 * version <em>within</em> a release run. The realizable, no-plugin-fork way to give
 * each module its own version is therefore to rewrite the POMs in a preflight
 * invocation; the <em>next</em> {@code unleash:perform} then reads the per-module
 * versions from those POMs. The {@code release-with-policy.sh} wrapper chains the
 * two phases so it is one command for the operator.
 *
 * <p>This step reads {@code release-versions.yml} at the parent — simple
 * {@code module: targetReleaseVersion} lines — and for each listed module sets its
 * POM {@code <version>} to {@code <target>-SNAPSHOT} and rewrites every sibling
 * {@code <dependency>} reference to it so the reactor stays consistent. unleash
 * then strips {@code -SNAPSHOT} and releases exactly those per-module versions.
 *
 * <p>Meant to be the only step in {@code fix/version-policy-workflow}: it edits and
 * ends (BUILD SUCCESS) without releasing anything itself.
 */
@ProcessingStep(id = "applyVersionPolicy", description = "Preflight: rewrite each module's POM version per release-versions.yml so the next release uses per-module versions.", requiresOnline = false)
public class ApplyVersionPolicyStep implements CDIMojoProcessingStep {
  public static final String POLICY_FILE = "release-versions.yml";

  @Inject
  private Logger log;
  @Inject
  private MavenProject project;

  @Override
  public void execute(ExecutionContext context) throws MojoExecutionException, MojoFailureException {
    File parentDir = this.project.getBasedir();
    File policyFile = new File(parentDir, POLICY_FILE);
    if (!policyFile.isFile()) {
      this.log.info("applyVersionPolicy: no " + POLICY_FILE + " found — nothing to apply (default uniform policy).");
      return;
    }
    try {
      Map<String, String> policy = readPolicy(policyFile); // module-leaf -> target release version
      if (policy.isEmpty()) {
        this.log.info("applyVersionPolicy: " + POLICY_FILE + " is empty — nothing to apply.");
        return;
      }

      // Map every module path to its own artifactId, and remember the target SNAPSHOT
      // for the modules the policy names (keyed by artifactId for dependency rewrites).
      List<String> submodules = Modules.readSubmodulePaths(parentDir);
      Map<String, File> dirByLeaf = new LinkedHashMap<>();
      dirByLeaf.put(leafOf(parentDir), parentDir);
      for (String sub : submodules) {
        dirByLeaf.put(Modules.leaf(sub), new File(parentDir, sub));
      }
      Map<String, String> targetSnapshotByArtifact = new LinkedHashMap<>();
      for (Map.Entry<String, String> e : policy.entrySet()) {
        File dir = dirByLeaf.get(e.getKey());
        if (dir == null) {
          this.log.warn("applyVersionPolicy: policy names unknown module '" + e.getKey() + "' — skipping.");
          continue;
        }
        String artifactId = Modules.first(Modules.pomText(dir), "artifactId");
        targetSnapshotByArtifact.put(artifactId, e.getValue() + "-SNAPSHOT");
      }

      // Rewrite every module POM: its own version (if in the policy) + any sibling dep refs.
      for (Map.Entry<String, File> e : dirByLeaf.entrySet()) {
        File dir = e.getValue();
        File pom = new File(dir, "pom.xml");
        String xml = Modules.pomText(dir);
        String target = policy.get(e.getKey());
        if (target != null) {
          xml = Modules.setProjectVersion(xml, target + "-SNAPSHOT");
        }
        for (Map.Entry<String, String> dep : targetSnapshotByArtifact.entrySet()) {
          xml = Modules.setDependencyVersion(xml, dep.getKey(), dep.getValue());
        }
        Files.write(pom.toPath(), xml.getBytes(StandardCharsets.UTF_8));
      }

      this.log.info("applyVersionPolicy: applied per-module version policy from " + POLICY_FILE + " ("
          + policy.size() + " module(s)). Re-run unleash:perform to release — or use release-with-policy.sh.");
      for (Map.Entry<String, String> e : policy.entrySet()) {
        this.log.info("applyVersionPolicy:   " + e.getKey() + " -> " + e.getValue());
      }
    } catch (IOException e) {
      throw new MojoExecutionException("applyVersionPolicy: could not apply the version policy: " + e.getMessage(), e);
    }
  }

  private static String leafOf(File dir) {
    return dir.getName();
  }

  /** Parse simple {@code key: value} lines (a minimal YAML subset); '#' starts a comment. */
  private Map<String, String> readPolicy(File file) throws IOException {
    Map<String, String> policy = new LinkedHashMap<>();
    for (String raw : Files.readAllLines(file.toPath(), StandardCharsets.UTF_8)) {
      String line = raw.trim();
      int hash = line.indexOf('#');
      if (hash >= 0) {
        line = line.substring(0, hash).trim();
      }
      if (line.isEmpty()) {
        continue;
      }
      int colon = line.indexOf(':');
      if (colon > 0) {
        String key = line.substring(0, colon).trim();
        String value = line.substring(colon + 1).trim();
        if (!key.isEmpty() && !value.isEmpty()) {
          policy.put(key, value);
        }
      }
    }
    return policy;
  }
}
