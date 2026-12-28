# SupaBird plugin for Woodpecker CI

Save a release announcement as a draft in [SupaBird](https://supabird.io), your social media growth agent, or schedule it to your social accounts, from a [Woodpecker CI](https://woodpecker-ci.org) pipeline.

SupaBird is a paid service with a free trial. This plugin's code is MIT.

## Install

There is nothing to install: add a step that uses the image.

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

The API key, every setting, the placeholders and scheduling are described in [docs.md](docs.md).

The image is built for `linux/amd64` and `linux/arm64` and runs as a non-root user (65534).

[Privacy](https://supabird.io/privacy) · [Terms](https://supabird.io/terms)

## Developing

```shell
shellcheck plugin.sh
bats tests   # needs bash and jq; curl is faked, nothing leaves the machine
docker build -t woodpecker-supabird .
docker run --rm -e PLUGIN_API_KEY -e PLUGIN_TEXT='Hello' woodpecker-supabird
```

A release is a tag `vX.Y.Z`: GitHub Actions builds and pushes the image.

## License

MIT
