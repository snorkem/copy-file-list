"""Tests for resuming interrupted copies: temporary-file copies, size checks and duplicates."""

import os
import shutil

import pytest

import copy_file_list
from conftest import list_files, read_file, write_file


# --- FileCopier ---------------------------------------------------------------

def test_copy_leaves_no_partial_file(tmp_path, logger):
    src = write_file(str(tmp_path / 'src' / 'clip.mov'), 'source data')
    dest = str(tmp_path / 'dest' / 'clip.mov')

    copier = copy_file_list.FileCopier(logger)
    assert copier.copy_files([(src, dest)]) == (1, len('source data'))

    assert read_file(dest) == 'source data'
    assert list_files(str(tmp_path / 'dest')) == ['clip.mov']


def test_interrupted_copy_leaves_nothing_under_final_name(tmp_path, logger, monkeypatch):
    src = write_file(str(tmp_path / 'src' / 'clip.mov'), 'source data')
    dest = str(tmp_path / 'dest' / 'clip.mov')

    def interrupted_copy(src_path, dest_path):
        write_file(dest_path, 'sour')  # Half-written file
        raise KeyboardInterrupt

    monkeypatch.setattr(shutil, 'copy2', interrupted_copy)
    copier = copy_file_list.FileCopier(logger)
    with pytest.raises(KeyboardInterrupt):
        copier.copy_files([(src, dest)])

    assert list_files(str(tmp_path / 'dest')) == []


def test_failed_verification_leaves_no_file(tmp_path, logger, monkeypatch):
    src = write_file(str(tmp_path / 'src' / 'clip.mov'), 'source data')
    dest = str(tmp_path / 'dest' / 'clip.mov')

    copier = copy_file_list.FileCopier(logger, verify=True)
    monkeypatch.setattr(copier, '_verify_copy', lambda src_path, dest_path: False)
    assert copier.copy_files([(src, dest)]) == (0, 0)

    assert list_files(str(tmp_path / 'dest')) == []
    assert copier.copy_failures[0][2] == 'File verification failed'


def test_failed_verification_keeps_existing_file(tmp_path, logger, monkeypatch):
    src = write_file(str(tmp_path / 'src' / 'clip.mov'), 'source data')
    dest = write_file(str(tmp_path / 'dest' / 'clip.mov'), 'old')

    copier = copy_file_list.FileCopier(logger, verify=True)
    monkeypatch.setattr(copier, '_verify_copy', lambda src_path, dest_path: False)
    copier.copy_files([(src, dest)])

    assert read_file(dest) == 'old'
    assert list_files(str(tmp_path / 'dest')) == ['clip.mov']


def test_files_match(tmp_path, logger):
    src = write_file(str(tmp_path / 'a'), 'same size A')
    copier = copy_file_list.FileCopier(logger)

    assert copier.files_match(src, write_file(str(tmp_path / 'b'), 'same size A'))
    assert not copier.files_match(src, write_file(str(tmp_path / 'c'), 'same size B'))
    assert not copier.files_match(src, write_file(str(tmp_path / 'd'), 'shorter'))


# --- Both implementations -----------------------------------------------------

def test_complete_existing_file_is_skipped(tool):
    write_file(os.path.join(tool.src, 'clip.mov'), 'source data')
    write_file(os.path.join(tool.dest, 'clip.mov'), 'source data')

    tool.run(['clip.mov'])

    assert 'REPLACING' not in tool.log_text()
    assert 'Files replaced (did not match source): 0' in tool.log_text()


def test_incomplete_existing_file_is_replaced(tool):
    write_file(os.path.join(tool.src, 'clip.mov'), 'source data')
    write_file(os.path.join(tool.dest, 'clip.mov'), 'sour')  # Left by an interrupted copy

    tool.run(['clip.mov'])

    assert read_file(os.path.join(tool.dest, 'clip.mov')) == 'source data'
    assert 'REPLACING: ' + os.path.join(tool.dest, 'clip.mov') in tool.log_text()
    assert 'Files replaced (did not match source): 1' in tool.log_text()
    assert list_files(tool.dest) == ['clip.mov']


def test_dry_run_reports_replacement_without_copying(tool):
    write_file(os.path.join(tool.src, 'clip.mov'), 'source data')
    write_file(os.path.join(tool.dest, 'clip.mov'), 'sour')

    result = tool.run(['clip.mov'], '-n')

    assert read_file(os.path.join(tool.dest, 'clip.mov')) == 'sour'
    assert 'WOULD REPLACE: ' in tool.all_output(result)


def test_duplicate_names_from_two_sources_copy_once(tool, tmp_path):
    second_src = str(tmp_path / 'src2')
    write_file(os.path.join(tool.src, 'clip.mov'), 'from first drive')
    write_file(os.path.join(second_src, 'clip.mov'), 'from second drive')

    tool.run(['clip.mov'], sources=[tool.src, second_src])

    assert read_file(os.path.join(tool.dest, 'clip.mov')) == 'from first drive'
    assert 'SKIPPED duplicate: ' + os.path.join(second_src, 'clip.mov') in tool.log_text()
    assert 'Duplicate filenames skipped: 1' in tool.log_text()


# --- Python only (the zsh script has no --verify) ----------------------------

def test_verify_replaces_same_size_file_with_different_content(python_tool):
    write_file(os.path.join(python_tool.src, 'clip.mov'), 'source data')
    write_file(os.path.join(python_tool.dest, 'clip.mov'), 'corrupted!!')  # Same size

    python_tool.run(['clip.mov'])
    assert read_file(os.path.join(python_tool.dest, 'clip.mov')) == 'corrupted!!'

    python_tool.run(['clip.mov'], '--verify')
    assert read_file(os.path.join(python_tool.dest, 'clip.mov')) == 'source data'
