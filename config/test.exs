# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

import Config

config :junit_formatter,
  print_report_file: true,
  include_filename?: true,
  include_file_line?: true

# Recent Ash releases (seen with 3.43.3) require this to compile the Ash resources defined in tests.
config :ash, default_string_length_count: :codepoints
