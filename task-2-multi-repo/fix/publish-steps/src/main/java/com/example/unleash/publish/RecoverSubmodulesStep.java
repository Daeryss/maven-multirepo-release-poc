package com.example.unleash.publish;

import java.io.File;
import java.io.IOException;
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
 * Preflight recovery for an atomic publish that was interrupted by a crash.
 *
 * <p>Placed FIRST in the workflow — before {@code setReleaseVersions} touches any
 * POM — which is what makes recovery safe (the earlier provider-only attempt ran
 * inside {@code commit()}, after the POMs were edited, and {@code reset --hard}
 * wiped the in-flight edits). This step only ever <em>rolls the publish forward</em>:
 * it re-pushes the exact revisions {@link PublishScmStep} journaled, which is
 * idempotent (already-pushed repos are up to date) and never resets a working tree.
 *
 * <p>If it finds and completes a journal it aborts the current run with a clear
 * message, so the operator re-runs deliberately for a fresh release (rather than
 * silently stacking a second release on top of the recovered one). With no
 * journal it is a no-op and the release proceeds normally.
 */
@ProcessingStep(id = "recoverSubmodules", description = "Preflight: completes (rolls forward) a publish interrupted by a crash, using the durable journal.", requiresOnline = true)
public class RecoverSubmodulesStep implements CDIMojoProcessingStep {
  @Inject
  private Logger log;
  @Inject
  private MavenProject project;

  @Override
  public void execute(ExecutionContext context) throws MojoExecutionException, MojoFailureException {
    File parentDir = this.project.getBasedir();
    if (!PublishJournal.exists(parentDir)) {
      return; // normal release — nothing to recover
    }
    List<PublishJournal.Entry> plan;
    try {
      plan = PublishJournal.read(parentDir);
    } catch (IOException e) {
      throw new MojoExecutionException("recoverSubmodules: could not read the publish journal: " + e.getMessage(), e);
    }
    this.log.info("recoverSubmodules: a previous release's publish was interrupted. Rolling it forward ("
        + plan.size() + " repo(s)).");
    for (PublishJournal.Entry e : plan) {
      File repoDir = ".".equals(e.relPath) ? parentDir : new File(parentDir, e.relPath);
      rollForward(repoDir, e);
    }
    PublishJournal.clear(parentDir);
    throw new MojoExecutionException("recoverSubmodules: completed the previous release's interrupted publish. "
        + "Verify the released versions, then re-run unleash:perform if you want a NEW release.");
  }

  private void rollForward(File repoDir, PublishJournal.Entry e) throws MojoExecutionException {
    Git git = null;
    try {
      Repository repo = new FileRepositoryBuilder().findGitDir(repoDir).build();
      git = Git.wrap(repo);
      // Push the exact journaled revision to its branch (+ tags). Idempotent: a repo
      // that was already published is simply up to date.
      RefSpec spec = new RefSpec(e.sha + ":refs/heads/" + e.branch);
      git.push().setRemote("origin").setRefSpecs(spec).setPushTags().call();
      this.log.info("recoverSubmodules: rolled forward '" + e.relPath + "' -> " + e.sha + " (branch '" + e.branch + "').");
    } catch (TransportException te) {
      if (te.getMessage() != null && te.getMessage().contains("Nothing to push")) {
        this.log.info("recoverSubmodules: '" + e.relPath + "' already up to date.");
      } else {
        throw new MojoExecutionException("recoverSubmodules: failed to roll forward '" + e.relPath + "': " + te.getMessage(), te);
      }
    } catch (IOException | GitAPIException ex) {
      throw new MojoExecutionException("recoverSubmodules: failed to roll forward '" + e.relPath + "': " + ex.getMessage(), ex);
    } finally {
      if (git != null) {
        git.close();
      }
    }
  }
}
