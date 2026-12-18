# GraphAcademy Contributions

Community-contributed content for [Neo4j GraphAcademy](https://graphacademy.neo4j.com).
This repository is listed under `posts:` in the GraphAcademy content registry
(`apps/web/registry.yml`), and its content is fetched into the platform at container startup.

## Structure

```
content/
  posts/
    {slug}/
      post.yml      # metadata: title, author, excerpt, status, publishedAt, ...
      post.mdx      # post body
      images/       # cover.webp and any images referenced in the post
  partners/         # optional co-branding partner files, {slug}.yml
```

Posts use the same format as posts in the GraphAcademy monorepo. See the posts README
(`packages/internal/content/posts/README.md`) for the full `post.yml` reference.

## Contributing a post

1. Create `content/posts/{slug}/` with a URL-friendly slug.
2. Add `post.yml` and `post.mdx`. Start with `status: draft`.
3. Open a pull request. Set `status: ready` when it is ready for review.

A post with the same slug in the monorepo always wins over one from this repository.
