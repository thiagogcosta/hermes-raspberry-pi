#!/usr/bin/env python3
"""Collect the films of Cine São Carlos from csingresso.com.br.

1. asks the local browser server (POST /dom) for the fully rendered DOM of the city page
   (the site is an Angular app: the raw HTML is an empty shell);
2. finds the element titled "Filmes em cartaz";
3. reads the film names (.movie-name) in the block right below it;
4. prints the date (America/Sao_Paulo) and the list, for the Hermes agent to record.

Standard library only. Prints a line starting with "ERRO:" when something goes wrong.
"""

import json
import os
import sys
import urllib.request
from datetime import datetime, timedelta, timezone
from html.parser import HTMLParser

URL = 'https://csingresso.com.br/home/cidade/3548906'
BROWSER = 'http://localhost:%s' % os.environ.get('BROWSER_SERVER_PORT', '5555')
VOID = {
    'area',
    'base',
    'br',
    'col',
    'embed',
    'hr',
    'img',
    'input',
    'link',
    'meta',
    'source',
    'track',
    'wbr',
}
WEEKDAYS = [
    'segunda-feira',
    'terça-feira',
    'quarta-feira',
    'quinta-feira',
    'sexta-feira',
    'sábado',
    'domingo',
]


class Node:
    def __init__(self, tag, attrs, parent):
        self.tag, self.parent, self.children, self.text = tag, parent, [], []
        self.classes = set((dict(attrs).get('class') or '').split())

    def all_text(self):
        return ' '.join(''.join(self.text).split())

    def descendants(self):
        for c in self.children:
            yield c
            yield from c.descendants()


class Tree(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.root = Node('#root', [], None)
        self.cur = self.root

    def handle_starttag(self, tag, attrs):
        n = Node(tag, attrs, self.cur)
        self.cur.children.append(n)
        if tag not in VOID:
            self.cur = n

    def handle_endtag(self, tag):
        n = self.cur
        while n is not None and n.tag != tag:
            n = n.parent
        if n is not None and n.parent is not None:
            self.cur = n.parent

    def handle_data(self, data):
        self.cur.text.append(data)
        # also feed ancestors' text so all_text() of a container includes its children
        n = self.cur.parent
        while n is not None:
            n.text.append(data)
            n = n.parent


def films_below_title(html):
    tree = Tree()
    tree.feed(html)
    title = next(
        (
            n
            for n in tree.root.descendants()
            if n.tag == 'p'
            and 'title-cartaz' in n.classes
            and 'filmes em cartaz' in n.all_text().lower()
        ),
        None,
    )
    if title is None:
        raise ValueError(
            'não encontrei o título "Filmes em cartaz" no DOM (o layout do site mudou?)'
        )
    # the title sits in a wrapper div; the films are in the sibling div(s) right below it
    wrapper = title.parent
    siblings = wrapper.parent.children
    names = []
    for sib in siblings[siblings.index(wrapper) + 1 :]:
        if any('title-cartaz' in d.classes for d in sib.descendants()):
            break  # another section starts here
        for d in sib.descendants():
            if 'movie-name' in d.classes:
                name = d.all_text()
                if name and name not in names:
                    names.append(name)
    return names


def render_dom():
    body = json.dumps(
        {'url': URL, 'wait_for': '.movie-name', 'timeout_ms': 45000}
    ).encode()
    req = urllib.request.Request(
        BROWSER + '/dom', data=body, headers={'Content-Type': 'application/json'}
    )
    with urllib.request.urlopen(req, timeout=90) as r:
        return json.load(r)['html']


def today():
    try:
        from zoneinfo import ZoneInfo

        now = datetime.now(ZoneInfo('America/Sao_Paulo'))
    except Exception:  # no tzdata in the container; Brazil has had no DST since 2019
        now = datetime.now(timezone(timedelta(hours=-3)))
    return now.strftime('%Y-%m-%d'), now.strftime('%d/%m/%Y'), WEEKDAYS[now.weekday()]


def main():
    try:
        if (
            len(sys.argv) > 1
        ):  # test mode: parse a saved DOM file instead of the live site
            html = open(sys.argv[1], encoding='utf-8').read()
        else:
            html = render_dom()
        films = films_below_title(html)
    except Exception as e:
        print('ERRO: %s' % e)
        return
    iso, br, weekday = today()
    print('DATA: %s (%s, %s)' % (br, weekday, iso))
    print('FONTE: %s' % URL)
    if not films:
        print('FILMES: nenhum filme listado em "Filmes em cartaz"')
        return
    print('FILMES (%d):' % len(films))
    for f in films:
        print('- %s' % f)


if __name__ == '__main__':
    main()
