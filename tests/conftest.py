"""Shared fixtures for the copy_file_list tests."""

import os
import shutil
import subprocess
import sys

import pytest

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, REPO_ROOT)
sys.path.insert(0, os.path.join(REPO_ROOT, 'src'))

import copy_file_list  # noqa: E402

ZSH = shutil.which('zsh')


def write_file(path, content='x'):
    """Create a file (and its parent folders) with the given text content."""
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, 'w') as f:
        f.write(content)
    return path


def read_file(path):
    with open(path) as f:
        return f.read()


def list_files(root):
    """Return all files under root as sorted paths relative to it."""
    result = []
    for dirpath, _, filenames in os.walk(root):
        for filename in filenames:
            result.append(os.path.relpath(os.path.join(dirpath, filename), root))
    return sorted(result)


class ToolRunner:
    """Runs one implementation (Python CLI or zsh script) against a test layout."""

    def __init__(self, implementation, tmp_path):
        self.implementation = implementation
        self.src = str(tmp_path / 'src')
        self.dest = str(tmp_path / 'dest')
        self.log = str(tmp_path / 'logs' / 'log.txt')
        self.list_file = str(tmp_path / 'list.txt')
        os.makedirs(self.src)
        os.makedirs(self.dest)
        os.makedirs(os.path.dirname(self.log))  # Dry runs don't create the log folder

    def run(self, patterns, *extra_args, sources=None):
        """Run the tool with a file list of the given patterns and return the result."""
        with open(self.list_file, 'w') as f:
            f.write('\n'.join(patterns) + '\n')
        sources = sources or [self.src]

        if self.implementation == 'python':
            command = [sys.executable, os.path.join(REPO_ROOT, 'copy_file_list.py')]
            for source in sources:
                command += ['-s', source]
            command += ['-d', self.dest]
        else:
            command = [ZSH, os.path.join(REPO_ROOT, 'copy_file_list.sh'),
                       '-s', ','.join(sources), '-d', self.dest]
        command += ['-f', self.list_file, '-l', self.log, *extra_args]

        result = subprocess.run(command, capture_output=True, text=True, timeout=60)
        assert result.returncode == 0, result.stdout + result.stderr
        return result

    def log_text(self):
        return read_file(self.log)

    def all_output(self, result):
        """Console output plus the log file, if one was written (Python dry runs only print)."""
        log = read_file(self.log) if os.path.exists(self.log) else ''
        return result.stdout + result.stderr + log


@pytest.fixture(params=['python', 'zsh'])
def tool(request, tmp_path):
    """A ToolRunner for each implementation; zsh runs are skipped when zsh is missing."""
    if request.param == 'zsh' and ZSH is None:
        pytest.skip('zsh is not installed')
    return ToolRunner(request.param, tmp_path)


@pytest.fixture
def python_tool(tmp_path):
    """A ToolRunner for the Python CLI only (for options the zsh script lacks)."""
    return ToolRunner('python', tmp_path)


@pytest.fixture
def logger(tmp_path):
    return copy_file_list.Logger(str(tmp_path / 'logs' / 'unit.txt'))
