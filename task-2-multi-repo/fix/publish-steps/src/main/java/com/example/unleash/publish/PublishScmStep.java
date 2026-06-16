package com.example.unleash.publish;

import java.io.File;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.ArrayList;
import java.util.List;

import javax.inject.Inject;

import org.apache.maven.plugin.MojoExecutionException;
import org.apache.maven.plugin.MojoFailureException;
import org.apache.maven.project.MavenProject;
import org.eclipse.jgit.api.Git;
import org.eclipse.jgit.api.errors.GitAPIException;
import org.eclipse.jgit.api.errors.TransportException;
import org.eclipse.jgit.lib.Repository;
import org.eclipse.jgit.storage.file.FileRepositoryBuilder;
import org.eclipse.jgit.transport.RefSpec;

import com.itemis.maven.plugins.cdi.CDIMojoProcessingStep;
import com.itemis.maven.plugins.cdi.ExecutionContext;
import com.itemis.maven.plugins.cdi.annotations.ProcessingStep;
import com.itemis.maven.plugins.cdi.logging.Logger;

/**
 * The final phase of an atomic multi-repo release.
 *
 * <p>With {@code -Dunleash.atomicPublish=true} the submodule-aware SCM provider
 * makes every commit/tag locally and pushes <em>nothing</em>. This step, placed
 * last in the workflow (after {@code deployArtifacts}), performs all the deferred
 * pushes in one phase: each submodule first (so the gitlink the parent records is
 * reachable on its remote), then the parent's branch and tags.
 *
 * <p>The payoff: a graceful failure at any earlier step leaves <em>zero</em> state
 * on any remote, because no push happened until here.
 */
@ProcessingStep(id = "publishScm", description = "Atomic publish: pushes every submodule then the parent (branches + tags) in one final phase.", requiresOnline = true)
public class PublishScmStep implements CDIMojoProcessingStep {
  @Inject
  private Logger log;
  @Inject
  private MavenProject project;

  @Override
  public void execute(ExecutionContext context) throws MojoExecutionException, MojoFailureException {
    File parentDir = this.project.getBasedir();
    List<String> submodules = readSubmodulePaths(parentDir);
    this.log.info("publishScm: atomic publish phase — pushing " + submodules.size()
        + " submodule(s), then the parent.");

    // Journal the publish plan (repo -> branch + HEAD) BEFORE the first push, so a
    // crash mid-publish can be rolled forward by recoverSubmodules on the next run.
    List<PublishJournal.Entry> plan = new ArrayList<>();
    for (String submodule : submodules) {
      plan.add(entryFor(new File(parentDir, submodule), submodule));
    }
    plan.add(entryFor(parentDir, "."));
    try {
      PublishJournal.write(parentDir, plan);
    } catch (IOException e) {
      throw new MojoExecutionException("publishScm: could not write the publish journal: " + e.getMessage(), e);
    }

    // Submodules first, so the parent's gitlink pointers are reachable on their remotes.
    for (String submodule : submodules) {
      pushAll(new File(parentDir, submodule), "submodule '" + submodule + "'");
    }
    // Then the parent: branch + tags.
    pushAll(parentDir, "parent");

    PublishJournal.clear(parentDir);
    this.log.info("publishScm: all repositories published.");
  }

  private PublishJournal.Entry entryFor(File repoDir, String relPath) throws MojoExecutionException {
    Git git = null;
    try {
      Repository repo = new FileRepositoryBuilder().findGitDir(repoDir).build();
      git = Git.wrap(repo);
      return new PublishJournal.Entry(relPath, repo.getBranch(), repo.resolve("HEAD").getName());
    } catch (IOException e) {
      throw new MojoExecutionException("publishScm: could not read repo state for '" + relPath + "': " + e.getMessage(), e);
    } finally {
      if (git != null) {
        git.close();
      }
    }
  }

  private void pushAll(File repoDir, String label) throws MojoExecutionException {
    Git git = null;
    try {
      // findGitDir resolves a submodule's gitlink ".git" file as well as a normal repo.
      Repository repo = new FileRepositoryBuilder().findGitDir(repoDir).build();
      git = Git.wrap(repo);
      // Explicit refspec to origin/<branch> — does not depend on per-branch tracking
      // config (a bare push() can otherwise fail with "Nothing to push").
      String branch = repo.getBranch();
      RefSpec branchSpec = new RefSpec("refs/heads/" + branch + ":refs/heads/" + branch);
      // One push for branch + tags. (A separate setPushTags() call on a tag-less
      // submodule throws "Nothing to push"; combining avoids that.)
      git.push().setRemote("origin").setRefSpecs(branchSpec).setPushTags().call();
      this.log.info("publishScm: pushed " + label + " (branch '" + branch + "' + tags).");
    } catch (TransportException e) {
      if (e.getMessage() != null && e.getMessage().contains("Nothing to push")) {
        this.log.info("publishScm: nothing to publish for " + label + " (already up to date).");
      } else {
        throw new MojoExecutionException("publishScm: failed to push " + label + ": " + e.getMessage(), e);
      }
    } catch (IOException | GitAPIException e) {
      throw new MojoExecutionException("publishScm: failed to push " + label + ": " + e.getMessage(), e);
    } finally {
      if (git != null) {
        git.close();
      }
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
        String trimmed = line.trim();
        if (trimmed.startsWith("path")) {
          int eq = trimmed.indexOf('=');
          if (eq > 0) {
            paths.add(trimmed.substring(eq + 1).trim());
          }
        }
      }
    } catch (IOException e) {
      throw new MojoExecutionException("publishScm: could not read .gitmodules: " + e.getMessage(), e);
    }
    return paths;
  }
}
