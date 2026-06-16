package com.example.unleash.publish;

import java.io.File;
import java.io.IOException;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

import javax.inject.Inject;

import org.apache.maven.plugin.MojoExecutionException;
import org.apache.maven.plugin.MojoFailureException;
import org.apache.maven.project.MavenProject;
import org.eclipse.jgit.api.Git;
import org.eclipse.jgit.api.errors.GitAPIException;
import org.eclipse.jgit.lib.ObjectId;
import org.eclipse.jgit.lib.Ref;
import org.eclipse.jgit.lib.Repository;
import org.eclipse.jgit.revwalk.RevWalk;
import org.eclipse.jgit.storage.file.FileRepositoryBuilder;

import com.itemis.maven.plugins.cdi.CDIMojoProcessingStep;
import com.itemis.maven.plugins.cdi.ExecutionContext;
import com.itemis.maven.plugins.cdi.annotations.ProcessingStep;
import com.itemis.maven.plugins.cdi.logging.Logger;

/**
 * Validate mode (scope #21): check release readiness WITHOUT changing anything,
 * and fail fast with a precise report if the release would not be safe.
 *
 * <p>Meant to be the only step in a one-step workflow ({@code fix/validate-workflow}):
 * {@code mvn unleash:perform -Dworkflow=fix/validate-workflow}. If every check
 * passes the run ends with BUILD SUCCESS having touched nothing; if any check
 * fails it throws (BUILD FAILURE) with the list of problems.
 *
 * <p>Checks: each submodule is on a branch (not a detached HEAD), its remote is
 * reachable and the local branch is in sync / fast-forwardable, and there is no
 * dependency cycle among the modules. Version "burning" is intentionally left to
 * the {@code burnGuard} step of the real release workflow (noted in the report).
 */
@ProcessingStep(id = "validateRelease", description = "Validate release readiness (branch state, remote sync, dependency cycles) without making any change.", requiresOnline = true)
public class ValidateReleaseStep implements CDIMojoProcessingStep {
  @Inject
  private Logger log;
  @Inject
  private MavenProject project;

  @Override
  public void execute(ExecutionContext context) throws MojoExecutionException, MojoFailureException {
    File parentDir = this.project.getBasedir();
    List<String> problems = new ArrayList<>();
    List<String> checks = new ArrayList<>();
    try {
      List<String> submodules = Modules.readSubmodulePaths(parentDir);

      Map<String, String> artifactIdByPath = new LinkedHashMap<>();
      for (String path : submodules) {
        artifactIdByPath.put(path, Modules.first(Modules.pomText(new File(parentDir, path)), "artifactId"));
      }

      // 1. dependency cycle among modules
      if (Modules.hasCycle(parentDir, submodules, artifactIdByPath)) {
        problems.add("dependency cycle detected among modules (Maven would reject the reactor).");
      } else {
        checks.add("no dependency cycle among modules");
      }

      // 2. per-submodule SCM readiness
      for (String path : submodules) {
        validateOne(parentDir, path, problems, checks);
      }
    } catch (IOException e) {
      throw new MojoExecutionException("validateRelease: could not read project state: " + e.getMessage(), e);
    }

    StringBuilder b = new StringBuilder();
    b.append("\n========== RELEASE READINESS (validate — no changes made) ==========\n");
    for (String c : checks) {
      b.append("  [OK]   ").append(c).append("\n");
    }
    for (String p : problems) {
      b.append("  [FAIL] ").append(p).append("\n");
    }
    b.append("  [note] version burning is checked by the burnGuard step of the release workflow.\n");
    b.append("====================================================================\n");
    this.log.info(b.toString());

    if (!problems.isEmpty()) {
      throw new MojoExecutionException("validateRelease: NOT ready — " + problems.size()
          + " problem(s) found (see the readiness report above). No changes were made.");
    }
    this.log.info("validateRelease: ready — all checks passed. No changes were made.");
  }

  private void validateOne(File parentDir, String path, List<String> problems, List<String> checks) {
    File dir = new File(parentDir, path);
    Repository repo = null;
    try {
      repo = new FileRepositoryBuilder().findGitDir(dir).build();
      String fullBranch = repo.getFullBranch();
      if (fullBranch == null || !fullBranch.startsWith("refs/heads/")) {
        problems.add("submodule '" + path + "' is on a detached HEAD (not a branch) — the release push would fail.");
        return;
      }
      String branch = repo.getBranch();

      Git git = Git.wrap(repo);
      Map<String, Ref> remoteRefs;
      try {
        remoteRefs = git.lsRemote().setRemote("origin").setHeads(true).callAsMap();
      } catch (GitAPIException e) {
        problems.add("submodule '" + path + "' remote is not reachable: " + e.getMessage());
        return;
      }
      Ref remoteBranch = remoteRefs.get("refs/heads/" + branch);
      if (remoteBranch == null || remoteBranch.getObjectId() == null) {
        checks.add("submodule '" + path + "' (branch '" + branch + "') — remote has no such branch yet (will be created)");
        return;
      }
      ObjectId remoteTip = remoteBranch.getObjectId();
      ObjectId localHead = repo.resolve("HEAD");
      if (remoteTip.equals(localHead)) {
        checks.add("submodule '" + path + "' (branch '" + branch + "') — in sync with remote");
        return;
      }
      boolean fastForwardable;
      try (RevWalk walk = new RevWalk(repo)) {
        fastForwardable = walk.isMergedInto(walk.parseCommit(remoteTip), walk.parseCommit(localHead));
      }
      if (fastForwardable) {
        checks.add("submodule '" + path + "' (branch '" + branch + "') — local ahead, push will fast-forward");
      } else {
        problems.add("submodule '" + path + "' has diverged from its remote branch '" + branch
            + "' — the release push would be non-fast-forward.");
      }
    } catch (IOException e) {
      problems.add("submodule '" + path + "' could not be inspected: " + e.getMessage());
    } finally {
      if (repo != null) {
        repo.close();
      }
    }
  }
}
