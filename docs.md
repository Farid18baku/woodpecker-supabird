---
name: SupaBird
description: Save a release announcement as a draft in SupaBird, or schedule it to your social accounts.
author: SupaBird
tags: [notifications, social, release, publish]
icon: https://raw.githubusercontent.com/Farid18baku/woodpecker-supabird/main/logo.png
containerImage: ghcr.io/farid18baku/woodpecker-supabird
containerImageUrl: https://github.com/Farid18baku/woodpecker-supabird/pkgs/container/woodpecker-supabird
url: https://github.com/Farid18baku/woodpecker-supabird
---

Announce a release on social media from your pipeline. The plugin saves the message as a **draft** in
[SupaBird](https://supabird.io), your social media growth agent: you read it there and publish it yourself. If you
choose to, it schedules the post instead. It has no post-now option.

SupaBird is a paid service with a free trial. The plugin's code is MIT.

```yaml
steps:
  - name: announce
    image: ghcr.io/farid18baku/woodpecker-supabird:1
    settings:
      api_key:
        from_secret: supabird_api_key
      text: '{repo_name} {tag} is out: {link}'
    when:
      - event: tag
```

## API key

Create a key in SupaBird under **Profile → API & Apps** and add it to Woodpecker as a secret, for example
`supabird_api_key`:

- Enable the secret for the events you use. `release` is **not** on by default. Leave `pull_request` off.
- Restrict the secret to the image `ghcr.io/farid18baku/woodpecker-supabird`
  ([plugins filter](https://woodpecker-ci.org/docs/usage/secrets#plugins-filter)), so no other step can read it.

## Settings

| Setting         | Default                          | Description                                                                                                 |
| --------------- | -------------------------------- | ----------------------------------------------------------------------------------------------------------- |
| `api_key`       | _none_                           | Your SupaBird API key. Use `from_secret`                                                                     |
| `text`          | `{repo_name} {tag} is out: {link}` | The message, with the placeholders below                                                                    |
| `schedule`      | `false`                          | `true` schedules the post on your real accounts instead of saving a draft                                    |
| `scheduled_at`  | next free posting slot           | ISO 8601 time in the future, such as `2030-01-31T09:00:00Z`. Needs `schedule: true`                          |
| `networks`      | X                                | A list of `x`, `linkedin`, `threads`, `bluesky`, `instagram`, `tiktok`, or `all`                             |
| `social_set`    | your default set                 | Which social set (brand) to use. Needed to schedule when your account has several                             |
| `fail_on_error` | `false`                          | `true` fails the step when SupaBird can't take the message. Otherwise the step only says so and passes        |

## Placeholders

| Placeholder                           | Value                                                                           |
| ------------------------------------- | ------------------------------------------------------------------------------- |
| `{repo}`, `{repo_name}`, `{owner}`    | `octocat/hello`, `hello`, `octocat`                                              |
| `{repo_url}`                          | The repository on your forge                                                     |
| `{tag}`                               | The tag (`tag` and `release` events)                                             |
| `{release_title}`                     | The release's title (`release` events)                                           |
| `{link}`                              | The release (`release` events), the release page of the tag (GitHub), else the forge's link for the event |
| `{title}`, `{message}`                | First line of the commit message, the whole message                              |
| `{author}`, `{branch}`                | Commit author and branch                                                         |
| `{commit}`, `{short_commit}`          | Commit hash, its first 8 characters                                              |
| `{pipeline_url}`, `{pipeline_number}` | The pipeline in Woodpecker                                                       |

If a placeholder you use has no value in a pipeline (say `{tag}` on a push), nothing is sent.

Use `{tag}` rather than `${CI_COMMIT_TAG}`: Woodpecker replaces `${...}` in the YAML before the step runs, and a
commit message put in that way can break the workflow file.

## Scheduling

```yaml
steps:
  - name: announce
    image: ghcr.io/farid18baku/woodpecker-supabird:1
    settings:
      api_key:
        from_secret: supabird_api_key
      text: '{release_title} is out. {link}'
      schedule: true
      networks: [x, linkedin]
      fail_on_error: true
    when:
      - event: release
```

A scheduled post is published at its time without another review.

## Good to know

- Running a pipeline again sends the message again, so you get a second draft or post.
- Text from commit messages, tags and release titles is written by other people. A draft lets you read it first.
- Posts to Instagram need media, and posts to TikTok need choices this plugin doesn't ask for. Save those as drafts
  and finish them in SupaBird.
- The plugin runs no commands from its settings, reads no file of the workspace and never prints the key. It sends
  only the message, the networks and the social set to `api.supabird.io`.
