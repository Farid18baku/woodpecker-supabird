FROM alpine:3.25

RUN apk add --no-cache bash ca-certificates curl jq
COPY plugin.sh /usr/local/bin/supabird-plugin
RUN chmod 0755 /usr/local/bin/supabird-plugin

# The plugin reads nothing from the workspace and writes only to /tmp.
USER 65534:65534
ENTRYPOINT ["/usr/local/bin/supabird-plugin"]
