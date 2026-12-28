# Publishing ic_agent to RubyGems

Use the [RubyGems release workflow](../.github/workflows/rubygems.yml)
after it lands on main. The repository Actions secret `RUBYGEMS_API_KEY`
should be a RubyGems API key scoped to pushing ic_agent. Only the push
step maps it to `GEM_HOST_API_KEY`. No local sign-in is needed.

## Normal release

1. Finish the release checks and merge the reviewed version into main.
   Check out the exact release commit with a clean working tree. Confirm
   the gemspec version agrees with the intended stable `vX.Y.Z` tag.
2. Build one gem, inspect the manifest and create its checksum.

   ```sh
   bundle exec rake build
   version=$(ruby -r./lib/ic_agent/version -e 'print IcAgent::VERSION')
   file="ic_agent-$version.gem"
   ruby test/package_check.rb "pkg/$file"
   (cd pkg && shasum -a 256 "$file" > "$file.sha256")
   ```

3. Attach both files to a draft GitHub Release for that commit. **Publishing
   the stable release starts the RubyGems push.** Use GitHub's UI or an
   authorized maintainer's GitHub CLI. A release created by another
   workflow using its default GITHUB_TOKEN may require manual dispatch.
   The separate Docker tag workflow is unchanged.
4. Follow all three jobs in Actions. The first checks the tag against main,
   compares the gem payload and dependency metadata to the tagged source,
   and tests a clean consumer. The second publishes the same verified bytes.
   The third fetches that exact version from RubyGems, checks its SHA-256
   and runs the installed consumer outside the checkout.

A bare tag, draft, prerelease or pull request never publishes this gem.
Workflow pull requests validate the existing v1.0.0 release without the
registry key. Avoid `rake release` for this process.

## Manual validation and recovery

In Actions select **RubyGems release → Run workflow**, select **main** and
supply an existing published stable release tag. Leave **publish** unchecked
to validate only. For an authorized backfill or retry, check **publish**.
The CLI equivalent for validation is

```sh
gh workflow run rubygems.yml --ref main -f tag=v1.0.0 -f publish=false
```

Use `-f publish=true` to publish. Repeating the workflow skips a push if
RubyGems already has the same version and SHA-256. A digest mismatch fails
the run. Inspect the release and registry before taking any further action.
If only the verification job failed, rerun just that job after the index
has propagated. Never overwrite or automatically yank a published version.
For a correction, prepare a new version and repeat the release checks.
