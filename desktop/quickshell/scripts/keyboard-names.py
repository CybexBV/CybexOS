#!/usr/bin/env python3
"""What the keyboard catalogue calls each layout asked for ("us", "us:dvorak"), as Settings does."""
import json
import sys

from system_settings_input import catalog


def names(wanted, entries):
    known = {}
    for entry in entries:
        known[entry['value']] = entry['label']
        for variant in entry['variants']:
            if variant['value']:
                known[f"{entry['value']}:{variant['value']}"] = variant['label']
    return {key: known[key] for key in wanted if key in known}


if __name__ == '__main__':
    print(json.dumps(names(sys.argv[1:], catalog())))
