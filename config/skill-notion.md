# Notion Skill

## Overview

Hermes is connected to the user's Notion workspace through the Notion MCP server
(`mcp_servers.notion` in config.yaml). Its tools appear with a `notion` prefix. The
integration only sees pages and databases that the user explicitly shared with it in Notion
(page menu → Connections → add the integration).

## When to Use

- The user asks to save, log or capture something ("anota no Notion", "save this to Notion")
- The user asks to find, read or summarise a page or database entry
- A scheduled agent needs to read tasks/notes or write its result somewhere durable

## How to Work

1. Search first (the Notion search tool) to find the target page or database; do not guess ids.
2. Before creating an entry in a database, read the database schema so property names and
   types match.
3. Prefer appending to an existing page or database over creating loose pages. Create a new
   page only when the user or a scheduled agent's prompt explicitly tells you to, and always as
   a child of the parent page named there (the API cannot create pages at the workspace root).
4. After a write, reply on Telegram with a one-line confirmation and the page title.
5. Never delete or overwrite content unless the user asked for exactly that.

## Errors

- "object not found" / 404: the page is not shared with the integration. Tell the user to
  share it in Notion (Connections) and try again.
- Tools missing: the user may need to run `/reload-mcp`, or `NOTION_TOKEN` is not set.
  Say so instead of pretending the action happened.
