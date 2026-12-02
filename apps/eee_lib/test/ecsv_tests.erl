%% unit tests for ecsv module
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

-module(ecsv_tests).
-include_lib("eunit/include/eunit.hrl").

-ifdef(TEST).
-compile(export_all).
-endif.

ecsv_decode_file_with_header_test() ->
    CsvContent = "key,type,encoding,value\nfoo,data,binary,21\nbar,data,string,hello\n",
    Path = write_temp_csv(CsvContent),
    try
        Entries = ecsv:decode_file(Path),
        ?assertEqual(2, length(Entries)),
        [E1, E2] = Entries,
        ?assertEqual("foo", maps:get(key, E1)),
        ?assertEqual("data", maps:get(type, E1)),
        ?assertEqual("binary", maps:get(encoding, E1)),
        ?assertEqual("21", maps:get(value, E1)),
        ?assertEqual("hello", maps:get(value, E2))
    after
        file:delete(Path)
    end.

ecsv_decode_file_with_comments_test() ->
    CsvContent = "# comment line\nkey,type,encoding,value\ndata1,data,binary,42\n",
    Path = write_temp_csv(CsvContent),
    try
        Entries = ecsv:decode_file(Path),
        ?assertEqual(1, length(Entries)),
        ?assertEqual("42", maps:get(value, hd(Entries)))
    after
        file:delete(Path)
    end.

ecsv_decode_file_with_supplied_header_test() ->
    CsvContent = "foo,bar,baz\n1,2,3\n4,5,6\n",
    Path = write_temp_csv(CsvContent),
    try
        Header = [a, b, c],
        Entries = ecsv:decode_file(Path, Header),
        %% First row is the CSV header itself, then data rows
        ?assertEqual(3, length(Entries)),
        [_CsvHeader, E2, E3] = Entries,
        ?assertEqual("1", maps:get(a, E2)),
        ?assertEqual("2", maps:get(b, E2)),
        ?assertEqual("3", maps:get(c, E2)),
        ?assertEqual("4", maps:get(a, E3)),
        ?assertEqual("5", maps:get(b, E3)),
        ?assertEqual("6", maps:get(c, E3))
    after
        file:delete(Path)
    end.

ecsv_decode_file_with_typed_header_test() ->
    CsvContent = "name,age,active\ntest,42,yes\n",
    Path = write_temp_csv(CsvContent),
    try
        Header = [{key, atom}, {value, binary}, {flag, binary}],
        Entries = ecsv:decode_file(Path, Header),
        %% First row is the CSV header itself
        ?assertEqual(2, length(Entries)),
        [_CsvHeader, Entry] = Entries,
        ?assertEqual(test, maps:get(key, Entry)),
        ?assertEqual(<<"42">>, maps:get(value, Entry)),
        ?assertEqual(<<"yes">>, maps:get(flag, Entry))
    after
        file:delete(Path)
    end.

ecsv_decode_nonexistent_file_test() ->
    ?assertError({enoent, _}, ecsv:decode_file("/nonexistent/file.csv")).

%% Helpers

write_temp_csv(Content) ->
    Unique = integer_to_list(erlang:unique_integer([positive])),
    Path = filename:join("/tmp", "ecsv_test_" ++ Unique ++ ".csv"),
    ok = file:write_file(Path, Content, [write]),
    Path.
