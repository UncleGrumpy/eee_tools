%% unit tests for eee_lib module - extended coverage
%% This is part of eee_tools
%%
%% Copyright (c) 2025 Winford (Uncle Grumpy) <winford@object.stream>
%% All rights reserved.
%%
%% Licensed under the Apache License, Version 2.0 (the "License");
%% you may not use this file except in compliance with the License.
%% You may obtain a copy of the License at
%%
%%     http://www.apache.org/licenses/LICENSE-2.0
%%
%% Unless required by applicable law or agreed to in writing, software
%% distributed under the License is distributed on an "AS IS" BASIS,
%% WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
%% See the License for the specific language governing permissions and
%% limitations under the License.
%%
%%
%% SPDX-FileCopyrightText: 2025 Winford (Uncle Grumpy) <winford@object.stream>
%% SPDX-License-Identifier: Apache-2.0 OR LGPL-2.1-or-later

-module(eee_lib_tests).
-include_lib("eunit/include/eunit.hrl").

-ifdef(TEST).
-compile(export_all).
-dialyzer({nowarn_function, parse_int_string_invalid_test/0}).
-endif.

parse_int_string_test() ->
    [
        ?assertEqual({ok, 1024}, eee_lib:parse_int_string("1k")),
        ?assertEqual({ok, 4096}, eee_lib:parse_int_string("4kb")),
        ?assertEqual({ok, 10240}, eee_lib:parse_int_string("10K")),
        ?assertEqual({ok, 1024}, eee_lib:parse_int_string("1KB")),
        ?assertEqual({ok, 1048576}, eee_lib:parse_int_string("1m")),
        ?assertEqual({ok, 1048576}, eee_lib:parse_int_string("1mb")),
        ?assertEqual({ok, 1048576}, eee_lib:parse_int_string("1M")),
        ?assertEqual({ok, 1048576}, eee_lib:parse_int_string("1MB")),
        ?assertEqual({ok, 4096}, eee_lib:parse_int_string("0x1000")),
        ?assertEqual({ok, 16}, eee_lib:parse_int_string("0x10")),
        ?assertEqual({ok, 1024}, eee_lib:parse_int_string("1024")),
        ?assertEqual({ok, 16}, eee_lib:parse_int_string("16"))
    ].

parse_int_string_errors_test() ->
    [
        ?assertEqual({error, no_integer}, eee_lib:parse_int_string("")),
        ?assertEqual({error, no_integer}, eee_lib:parse_int_string("eight")),
        ?assertEqual(
            {error, malformed_hex_integer},
            eee_lib:parse_int_string("0x one hundred")
        ),
        ?assertEqual({error, no_integer}, eee_lib:parse_int_string("onek")),
        ?assertEqual({error, no_integer}, eee_lib:parse_int_string("BOMB")),
        ?assertEqual({error, no_integer}, eee_lib:parse_int_string("KB")),
        ?assertEqual({error, no_integer}, eee_lib:parse_int_string("SUM"))
    ].

parse_int_string_invalid_test() ->
    [
        ?assertEqual({error, no_integer}, eee_lib:parse_int_string(atom)),
        ?assertEqual({error, no_integer}, eee_lib:parse_int_string(<<>>)),
        ?assertEqual(
            {error, no_integer},
            eee_lib:parse_int_string(#{size => 4, mod => "kb"})
        )
    ].

reverse_endian_test() ->
    [
        ?assertEqual(
            <<0, 64, 0, 127, 0, 0, 0, 1>>,
            eee_lib:reverse_endian(<<1, 0, 0, 0, 127, 0, 64, 0>>)
        ),
        ?assertNotEqual(<<1, 0, 1, 0>>, eee_lib:reverse_endian(<<1, 0, 1, 0>>)),
        ?assertEqual(<<>>, eee_lib:reverse_endian(<<>>)),
        ?assertEqual(<<1>>, eee_lib:reverse_endian(<<1>>)),
        ?assertEqual(
            <<$r, $a, $d, $a, $r>>,
            eee_lib:reverse_endian(<<$r, $a, $d, $a, $r>>)
        ),
        ?assertEqual(
            <<$o, $l, $l, $e, $h>>,
            eee_lib:reverse_endian(<<$h, $e, $l, $l, $o>>)
        )
    ].

%%-------------------------------------------------------------------
%% eee_lib:get_input_type/1 tests
%%-------------------------------------------------------------------
get_input_type_regular_file_test() ->
    Path = "/tmp/eee_lib_test_regular_file.txt",
    ok = file:write_file(Path, <<>>, [write]),
    try
        ?assertEqual(file, eee_lib:get_input_type(Path))
    after
        file:delete(Path)
    end.

get_input_type_nonexistent_test() ->
    ?assertError(
        {file_info_failure, _},
        eee_lib:get_input_type("/nonexistent/path/file.txt")
    ).

get_input_type_directory_test() ->
    ?assertError({unsupported_type, _}, eee_lib:get_input_type("/tmp")).

%%-------------------------------------------------------------------
%% eee_lib:get_tempfile/1 tests
%%-------------------------------------------------------------------
get_tempfile_creates_file_test() ->
    TempPath = eee_lib:get_tempfile("eee_test"),
    ?assert(is_list(TempPath)),
    ?assert(lists:prefix("eee_test", filename:basename(TempPath))),
    ok = file:delete(TempPath).

%%-------------------------------------------------------------------
%% eee_lib:port_execute_simple/2 and /3 tests
%%-------------------------------------------------------------------
port_execute_simple_echo_test() ->
    ?assertMatch(
        {ok, "hello"},
        eee_lib:port_execute_simple("echo", ["hello"], 5000)
    ).

port_execute_simple_true_test() ->
    ?assertEqual(ok, eee_lib:port_execute_simple("true", [], 5000)).

port_execute_simple_nonexistent_cmd_test() ->
    ?assertError(
        {enoent, _},
        eee_lib:port_execute_simple("nonexistent_command_xyz", [], 1000)
    ).

%%-------------------------------------------------------------------
%% eee_lib:port_execute_log/3 tests
%%-------------------------------------------------------------------
port_execute_log_to_none_test() ->
    %% When LogFile is 'none', should return {ok, Output}
    ?assertMatch(
        {ok, "hello"},
        eee_lib:port_execute_log("echo", ["hello"], none, 5000)
    ).

port_execute_log_to_file_test() ->
    Unique = integer_to_list(erlang:unique_integer([positive])),
    LogFile = "/tmp/eee_lib_log_test_" ++ Unique ++ ".log",
    try
        ?assertEqual(ok, eee_lib:port_execute_log("echo", ["hello"], LogFile, 5000)),
        {ok, Content} = file:read_file(LogFile),
        %% Should contain the command name and timestamp
        ?assert(string:str(binary_to_list(Content), "echo") > 0)
    after
        file:delete(LogFile)
    end.

port_execute_log_nonexistent_cmd_test() ->
    ?assertError(
        {enoent, _},
        eee_lib:port_execute_log("nonexistent_cmd_xyz", [], none, 5000)
    ).

%%-------------------------------------------------------------------
%% eee_lib:find_esptool/0 tests
%%-------------------------------------------------------------------
find_esptool_returns_string_or_false_test() ->
    Result = eee_lib:find_esptool(),
    ?assert(is_list(Result) orelse Result =:= false).

%%-------------------------------------------------------------------
%% eee_lib:reverse_endian roundtrip tests
%%-------------------------------------------------------------------
reverse_endian_roundtrip_empty_test() ->
    ?assertEqual(
        <<>>,
        eee_lib:reverse_endian(eee_lib:reverse_endian(<<>>))
    ).

reverse_endian_roundtrip_single_test() ->
    ?assertEqual(
        <<1>>,
        eee_lib:reverse_endian(eee_lib:reverse_endian(<<1>>))
    ).

reverse_endian_roundtrip_multi_test() ->
    ?assertEqual(
        <<1, 2, 3, 4, 5>>,
        eee_lib:reverse_endian(eee_lib:reverse_endian(<<1, 2, 3, 4, 5>>))
    ).
