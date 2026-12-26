function whats_my_ip
    dig TXT +short o-o.myaddr.l.google.com @ns1.google.com | awk -F'"' '{ print $2}'
end

function test_microphone
    arecord -vvv -f dat /dev/null
end
