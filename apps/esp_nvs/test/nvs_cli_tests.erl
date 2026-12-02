%% unit tests for nvs_cli module
%% This is part of eee_tools
%%
%% Copyright (c) 2026 Winford (Uncle Grumpy) <winford@object.stream>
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
%% SPDX-FileCopyrightText: 2026 Winford (Uncle Grumpy) <winford@object.stream>
%% SPDX-License-Identifier: Apache-2.0 OR LGPL-2.1-or-later

-module(nvs_cli_tests).
-include_lib("eunit/include/eunit.hrl").
-include("esp_nvs.hrl").
-include("nvs_cli.hrl").

-ifdef(TEST).
-compile(export_all).
-dialyzer({nowarn_function, parse_cli_args_missing_command_test/0}).
-dialyzer({nowarn_function, parse_cli_args_missing_output_test/0}).
-dialyzer({nowarn_function, parse_cli_args_invalid_size_test/0}).
-dialyzer({nowarn_function, parse_cli_args_nonexistent_outdir_test/0}).
-dialyzer({nowarn_function, parse_cli_args_unknown_command_test/0}).
-endif.

get_verbosity_levels_test() ->
    [
        ?assertEqual(quiet, nvs_cli:get_verbosity(0)),
        ?assertEqual(notice, nvs_cli:get_verbosity(1)),
        ?assertEqual(info, nvs_cli:get_verbosity(2)),
        ?assertEqual(debug, nvs_cli:get_verbosity(3)),
        ?assertEqual(debug, nvs_cli:get_verbosity(10))
    ].

to_safe_atom_from_binary_test() ->
    ?assertEqual(test_key, nvs_cli:to_safe_atom(<<"test_key">>)).

to_safe_atom_from_string_test() ->
    ?assertEqual(test_key, nvs_cli:to_safe_atom("test_key")).

to_safe_atom_trims_string_test() ->
    ?assertEqual(test_key, nvs_cli:to_safe_atom("  test_key  ")).

parse_cli_args_generate_test() ->
    %% Create a temp CSV file so get_input_type succeeds
    CsvContent = "key,type,encoding,value\nfoo,data,binary,21\n",
    CsvPath = write_temp_csv(CsvContent),
    OutPath = filename:join("/tmp", "nvs_cli_test_out.bin"),
    try
        {generate, Config} = nvs_cli:parse_cli_args(
            ["generate", CsvPath, OutPath],
            {undefined, #{verbosity => 3, size => ?NVS_PARTITION_SIZE_DEFAULT}}
        ),
        ?assertEqual(file, Config#config.input_type),
        ?assertEqual(OutPath, Config#config.output_file)
    after
        file:delete(CsvPath),
        file:delete(OutPath)
    end.

parse_cli_args_generate_with_size_test() ->
    CsvContent = "key,type,encoding,value\nfoo,data,binary,21\n",
    CsvPath = write_temp_csv(CsvContent),
    OutPath = filename:join("/tmp", "nvs_cli_test_size.bin"),
    try
        {generate, Config} = nvs_cli:parse_cli_args(
            ["generate", CsvPath, OutPath, "0x6000"], {undefined, #{verbosity => 3}}
        ),
        ?assertEqual(16#6000, Config#config.size)
    after
        file:delete(CsvPath),
        file:delete(OutPath)
    end.

parse_cli_args_generate_with_outdir_test() ->
    CsvContent = "key,type,encoding,value\nfoo,data,binary,21\n",
    CsvPath = write_temp_csv(CsvContent),
    try
        {generate, Config} = nvs_cli:parse_cli_args(
            ["generate", "--outdir", "/tmp", CsvPath, "/tmp/test_outdir.bin", "0x6000"],
            {undefined, #{verbosity => 3}}
        ),
        ?assert(lists:suffix("test_outdir.bin", Config#config.output_file))
    after
        file:delete(CsvPath),
        file:delete("/tmp/test_outdir.bin")
    end.

parse_cli_args_quiet_flag_test() ->
    CsvContent = "key,type,encoding,value\nfoo,data,binary,21\n",
    CsvPath = write_temp_csv(CsvContent),
    OutPath = filename:join("/tmp", "nvs_cli_test_quiet.bin"),
    try
        {generate, Config} = nvs_cli:parse_cli_args(
            ["generate", "-q", CsvPath, OutPath],
            {undefined, #{verbosity => 3, size => ?NVS_PARTITION_SIZE_DEFAULT}}
        ),
        ?assertEqual(0, Config#config.verbosity)
    after
        file:delete(CsvPath),
        file:delete(OutPath)
    end.

parse_cli_args_missing_command_test() ->
    ?assertError(
        _,
        nvs_cli:parse_cli_args([], {undefined, #{verbosity => 3}})
    ).

parse_cli_args_missing_output_test() ->
    CsvContent = "key,type,encoding,value\nfoo,data,binary,21\n",
    CsvPath = write_temp_csv(CsvContent),
    try
        ?assertError(
            _,
            nvs_cli:parse_cli_args([CsvPath], {generate, #{verbosity => 3}})
        )
    after
        file:delete(CsvPath)
    end.

parse_cli_args_invalid_size_test() ->
    CsvContent = "key,type,encoding,value\nfoo,data,binary,21\n",
    CsvPath = write_temp_csv(CsvContent),
    OutPath = filename:join("/tmp", "nvs_cli_test_badsize.bin"),
    try
        ?assertError(
            _,
            nvs_cli:parse_cli_args(
                ["generate", CsvPath, OutPath, "notanumber"], {undefined, #{verbosity => 3}}
            )
        )
    after
        file:delete(CsvPath),
        file:delete(OutPath)
    end.

parse_cli_args_nonexistent_outdir_test() ->
    CsvContent = "key,type,encoding,value\nfoo,data,binary,21\n",
    CsvPath = write_temp_csv(CsvContent),
    try
        ?assertError(
            _,
            nvs_cli:parse_cli_args(
                ["generate", "--outdir", "/nonexistent/dir", CsvPath, "/tmp/x.bin", "0x6000"],
                {undefined, #{verbosity => 3}}
            )
        )
    after
        file:delete(CsvPath)
    end.

parse_cli_args_unknown_command_test() ->
    ?assertError(
        _,
        nvs_cli:parse_cli_args(["foobar"], {undefined, #{verbosity => 3}})
    ).

%%-------------------------------------------------------------------
%% nvs_cli:format_config_record/1 tests
%%-------------------------------------------------------------------
nvs_cli_format_config_test() ->
    Cfg = #config{
        size = 16#6000,
        input_type = file,
        input_path = "/tmp/test.csv",
        verbosity = 3,
        output_file = "/tmp/test.bin"
    },
    Output = nvs_cli:format_config_record(Cfg),
    ?assert(is_list(Output)),
    ?assert(string:str(Output, "size") > 0).

%% Helpers

write_temp_csv(Content) ->
    Unique = integer_to_list(erlang:unique_integer([positive])),
    Path = filename:join("/tmp", "nvs_cli_test_" ++ Unique ++ ".csv"),
    ok = file:write_file(Path, Content, [write]),
    Path.
